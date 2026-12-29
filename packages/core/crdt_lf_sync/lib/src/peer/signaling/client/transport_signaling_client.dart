// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/connection_lifecycle.dart';
import 'package:crdt_lf_sync/src/common/client/handshake_gate.dart';
import 'package:crdt_lf_sync/src/common/client/status.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/peer/signaling/client/signaling_channel.dart';
import 'package:crdt_lf_sync/src/peer/signaling/client/signaling_client_strings.dart';
import 'package:crdt_lf_sync/src/peer/signaling/common/common.dart';

/// A [SignalingChannel] over the connections a [TransportConnector] opens.
///
/// Reconnects with exponential backoff plus jitter and retries forever by
/// default; each reconnect joins the room again. A refusal in
/// [SignalingProtocol.terminalErrors] stops it until the next [join].
class TransportSignalingClient implements SignalingChannel {
  /// Joins rooms over [connector], sending [token] with each join.
  TransportSignalingClient({
    required TransportConnector connector,
    this.token,
    Compressor? compressor,
    Duration? pingInterval,
    Duration? pingTimeout,
    Duration? handshakeTimeout,
    int? maxBufferSize,
    this.maxReconnectAttempts,
    Duration? reconnectBaseDelay,
    Duration? reconnectMaxDelay,
    Duration? reconnectJitter,
  })  : _handshakeTimeout = handshakeTimeout ?? Protocol.handshakeTimeout,
        _reconnectBaseDelay =
            reconnectBaseDelay ?? SignalingProtocol.reconnectBaseDelay,
        _reconnectMaxDelay =
            reconnectMaxDelay ?? SignalingProtocol.reconnectMaxDelay,
        _reconnectJitter = reconnectJitter ?? SignalingProtocol.reconnectJitter,
        _handshake = HandshakeGate(),
        _status = StreamController<ConnectionStatus>.broadcast(),
        _peerEvents = StreamController<SignalingPeerEvent>.broadcast(),
        _payloads = StreamController<SignalingPayload>.broadcast(),
        _errors = StreamController<ErrorMessage>.broadcast(),
        _faults = StreamController<SyncFault>.broadcast(),
        _peers = {} {
    _lifecycle = ConnectionLifecycle(
      name: 'TransportSignalingClient',
      handshake: _handshake,
      status: () => _statusValue,
      updateStatus: _updateStatus,
      isUnsupported: () => _stopped,
      transportFactory: () => Transport.create(connector),
      codec: CompressedCodec<Message>(
        JsonMessageCodec<Message>(
          toJson: (message) => message.toJson(),
          fromJson: (json) =>
              SignalingMessage.fromJson(json) ?? Message.fromJson(json),
        ),
        compressor: compressor ?? NoCompression.instance,
      ),
      openingType: SignalingMessageType.signalingJoin,
      open: _performJoin,
      reconnect: () => _lifecycle.connect(),
      ping: _sendPing,
      onConnected: () {},
      onDisconnected: () {},
      reconnectDelay: (attempts) => backoffDelay(
        attempts,
        baseDelay: _reconnectBaseDelay,
        maxDelay: _reconnectMaxDelay,
        jitter: _reconnectJitter,
      ),
      maxReconnectAttempts: maxReconnectAttempts,
      pingInterval: pingInterval ?? Protocol.pingInterval,
      pingTimeout: pingTimeout ?? Protocol.pingTimeout,
      maxBufferSize: maxBufferSize ?? Protocol.maxBufferSize,
      maxFrameSize: Protocol.maxFrameSize,
      maxMessageSize: Protocol.maxMessageSize,
      reportFault: _reportFault,
    );

    _lifecycle.messages.listen(_handleMessage);
  }

  /// The credential sent with each join, if any.
  final String? token;

  /// Maximum reconnect attempts, `null` retries forever.
  final int? maxReconnectAttempts;

  final Duration _handshakeTimeout;
  final Duration _reconnectBaseDelay;
  final Duration _reconnectMaxDelay;
  final Duration _reconnectJitter;
  final HandshakeGate _handshake;
  final StreamController<ConnectionStatus> _status;
  final StreamController<SignalingPeerEvent> _peerEvents;
  final StreamController<SignalingPayload> _payloads;
  final StreamController<ErrorMessage> _errors;
  final StreamController<SyncFault> _faults;
  final Set<PeerId> _peers;
  late final ConnectionLifecycle _lifecycle;

  ConnectionStatus _statusValue = ConnectionStatus.disconnected;
  String? _room;
  PeerId? _peerId;
  ErrorMessage? _refusal;
  bool _stopped = false;
  bool _closed = false;
  Future<void>? _leaving;
  int _leaveGeneration = 0;

  @override
  String? get room => _room;

  @override
  PeerId? get peerId => _peerId;

  @override
  ConnectionStatus get connectionStatusValue => _statusValue;

  @override
  Stream<ConnectionStatus> get connectionStatus => _status.stream;

  @override
  Set<PeerId> get peers => Set.unmodifiable(_peers);

  @override
  Stream<SignalingPeerEvent> get peerEvents => _peerEvents.stream;

  @override
  Stream<SignalingPayload> get payloads => _payloads.stream;

  @override
  Stream<ErrorMessage> get errors => _errors.stream;

  @override
  Stream<SyncFault> get faults => _faults.stream;

  @override
  ErrorMessage? get refusal => _refusal;

  /// Waits for a [leave] in progress first.
  ///
  /// Throws a [StateError] after [close], or while in another room or as
  /// another peer id.
  @override
  Future<bool> join({required String room, required PeerId peerId}) {
    _checkOpen();
    // The leave would clear the room this join is entering.
    final leaving = _leaving;
    if (leaving != null) {
      final generation = _leaveGeneration;
      return leaving.then(
        (_) async =>
            generation == _leaveGeneration &&
            await join(room: room, peerId: peerId),
      );
    }
    final current = _room;
    if (current != null && (current != room || _peerId != peerId)) {
      throw StateError(
        '[TransportSignalingClient] already in room $current as $_peerId: '
        'call leave() first.',
      );
    }

    _room = room;
    _peerId = peerId;
    _refusal = null;
    _stopped = false;
    return _lifecycle.connect();
  }

  /// Throws a [StateError] while not in a room.
  @override
  Future<void> send(PeerId to, String payload) {
    final room = _room;
    if (room == null || !_statusValue.isConnected) {
      throw StateError(
        '[TransportSignalingClient] join a room before sending.',
      );
    }

    return _lifecycle.send(
      SignalingSignalMessage(documentId: room, to: to, payload: payload),
      attemptReconnect: true,
    );
  }

  @override
  Future<void> leave() {
    _leaveGeneration++;
    return _leaving ??= _leave().whenComplete(() => _leaving = null);
  }

  Future<void> _leave() async {
    _stopped = false;
    await _lifecycle.disconnect();
    _room = null;
    _peerId = null;
    _clearPeers();
  }

  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    await leave();
    _closed = true;
    _lifecycle.dispose();
    await Future.wait([
      _status.close(),
      _peerEvents.close(),
      _payloads.close(),
      _errors.close(),
      _faults.close(),
    ]);
  }

  void _checkOpen() {
    if (_closed) {
      throw StateError('[TransportSignalingClient] is closed.');
    }
  }

  void _updateStatus(ConnectionStatus status) {
    // A refusal set the last status; the teardown after it says nothing new.
    if (_stopped) {
      return;
    }
    if (status == _statusValue) {
      return;
    }
    _statusValue = status;
    if (!_status.isClosed) {
      _status.add(status);
    }
  }

  Future<bool> _performJoin() {
    final join = SignalingJoinMessage(
      documentId: _room!,
      peerId: _peerId!,
      token: token,
    );

    return _handshake.perform(
      send: () => _lifecycle.send(join, attemptReconnect: false),
      timeout: _handshakeTimeout,
    );
  }

  Future<void> _sendPing() {
    return _lifecycle.send(
      Message.ping(
        documentId: _room ?? '',
        timestamp: clock.now().millisecondsSinceEpoch,
      ),
      attemptReconnect: true,
    );
  }

  void _handleMessage(Message message) {
    // An error may name no room: the host answers a frame it could not read.
    if (message is! ErrorMessage && message.documentId != _room) {
      return;
    }

    switch (message) {
      case SignalingJoinedMessage():
        _handleJoined(message);
      case SignalingPeerJoinedMessage(:final peerId):
        if (peerId != _peerId && _peers.add(peerId)) {
          _emitPeer(SignalingPeerEvent.joined(peerId));
        }
      case SignalingPeerLeftMessage(:final peerId):
        if (_peers.remove(peerId)) {
          _emitPeer(SignalingPeerEvent.left(peerId));
        }
      case SignalingSignalMessage(:final from?, :final payload):
        if (!_payloads.isClosed) {
          _payloads.add(SignalingPayload(from: from, payload: payload));
        }
      case ErrorMessage():
        _handleError(message);
      default:
        break;
    }
  }

  void _handleJoined(SignalingJoinedMessage message) {
    if (message.protocolVersion != Protocol.protocolVersion) {
      _refuse(
        ErrorMessage(
          documentId: message.documentId,
          code: Protocol.errorUnsupportedProtocolVersion,
          message:
              SignalingClientStrings.protocolMismatch(message.protocolVersion),
        ),
      );
      return;
    }

    // Peers kept across a reconnect: only the difference is news.
    final present = message.peers.where((peer) => peer != _peerId).toSet();
    final gone = _peers.difference(present);
    final added = present.difference(_peers);
    _peers
      ..removeAll(gone)
      ..addAll(added);
    gone.map(SignalingPeerEvent.left).forEach(_emitPeer);
    added.map(SignalingPeerEvent.joined).forEach(_emitPeer);

    _handshake.succeed();
  }

  void _handleError(ErrorMessage message) {
    if (!_errors.isClosed) {
      _errors.add(message);
    }
    if (SignalingProtocol.refusalErrors.contains(message.code)) {
      _refuse(message);
      return;
    }
    if (message.code == SignalingProtocol.errorPeerNotFound) {
      // The peer has just left the room.
      return;
    }
    _reportError(
      SignalingClientStrings.hostError,
      message,
      message.code == Protocol.errorMessageTooLarge ||
              message.code == Protocol.errorInvalidMessage
          ? SyncFaultKind.data
          : SyncFaultKind.connection,
    );
  }

  /// Reports [error] of the host; during a join it also explains why the join
  /// fails.
  void _reportError(String reason, ErrorMessage error, SyncFaultKind kind) {
    // Queued before a leave.
    if (!_lifecycle.wantsConnection) {
      return;
    }
    if (_handshake.inProgress) {
      _lifecycle.markLossExplained();
    }
    _reportFault(SyncFault(reason: reason, error: error, kind: kind));
  }

  void _reportFault(SyncFault fault) {
    if (!_faults.isClosed) {
      _faults.add(fault);
    }
  }

  /// Leaves the room after [error]; stops for a terminal code, else the
  /// reconnect loop joins again.
  void _refuse(ErrorMessage error) {
    _refusal = error;
    _reportError(
      SignalingClientStrings.refused,
      error,
      SyncFaultKind.refusal,
    );
    _clearPeers();
    _handshake.reset();

    if (!SignalingProtocol.terminalErrors.contains(error.code)) {
      return;
    }

    _updateStatus(
      error.code == Protocol.errorUnsupportedProtocolVersion
          ? ConnectionStatus.unsupported
          : ConnectionStatus.error,
    );
    _stopped = true;
    unawaited(_lifecycle.disconnect());
  }

  void _clearPeers() {
    final gone = List.of(_peers);
    _peers.clear();
    gone.map(SignalingPeerEvent.left).forEach(_emitPeer);
  }

  void _emitPeer(SignalingPeerEvent event) {
    if (!_peerEvents.isClosed) {
      _peerEvents.add(event);
    }
  }
}
