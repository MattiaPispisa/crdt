// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/src/common/client/handshake_gate.dart';
import 'package:crdt_lf_sync/src/common/client/status.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/fragment.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';

/// The connection lifecycle of a client: connect, disconnect, send, ping,
/// transport errors and reconnect.
///
/// Each connect builds a new [Transport]. A transport error or a missed pong
/// starts the reconnect loop, which stops on [disconnect].
class ConnectionLifecycle {
  /// Drives one connection.
  ///
  /// [status] reads the current status, and [updateStatus] sets it.
  /// [isUnsupported] tells whether the peer refused this build: no connect or
  /// reconnect runs while it is `true`. [onConnected] runs once a connect
  /// succeeds, and [onDisconnected] once [disconnect] closes the transport.
  /// [name] prefixes the assert texts. [open] runs the opening exchange, and
  /// only messages of [openingType] and pongs are sent before it completes.
  /// The reconnect loop calls [reconnect], waits [reconnectDelay] before each
  /// attempt, and gives up after [maxReconnectAttempts]; `null` for no limit.
  /// [ping] sends one ping. [onConnectionLost] runs on [disconnect] and on
  /// every transport error. A frame larger than [maxFrameSize] goes as
  /// fragments once the peer's [OpeningMessage] accepts them; an incoming
  /// fragmented message larger than [maxMessageSize] is dropped and reported
  /// to [reportFault]; an opening reply that large also stops the reconnect
  /// loop and sets [ConnectionStatus.error].
  /// Throws an [ArgumentError] for a [maxFrameSize] below
  /// [Fragmenter.minFrameSize].
  ConnectionLifecycle({
    required String name,
    required HandshakeGate handshake,
    required ConnectionStatus Function() status,
    required void Function(ConnectionStatus status) updateStatus,
    required bool Function() isUnsupported,
    required Transport Function() transportFactory,
    required CompressedCodec<Message> codec,
    required MessageTypeValue openingType,
    required Future<bool> Function() open,
    required Future<bool> Function() reconnect,
    required Future<void> Function() ping,
    required void Function() onConnected,
    required void Function() onDisconnected,
    required Duration Function(int attempts) reconnectDelay,
    required int? maxReconnectAttempts,
    required Duration pingInterval,
    required Duration pingTimeout,
    required int maxBufferSize,
    required int maxFrameSize,
    required int maxMessageSize,
    required void Function(SyncFault fault) reportFault,
    void Function()? onConnectionLost,
  })  : _name = name,
        _handshake = handshake,
        _status = status,
        _updateStatus = updateStatus,
        _isUnsupported = isUnsupported,
        _transportFactory = transportFactory,
        _codec = codec,
        _openingType = openingType,
        _open = open,
        _reconnect = reconnect,
        _ping = ping,
        _onConnected = onConnected,
        _onDisconnected = onDisconnected,
        _reconnectDelay = reconnectDelay,
        _maxReconnectAttempts = maxReconnectAttempts,
        _pingInterval = pingInterval,
        _pingTimeout = pingTimeout,
        _maxBufferSize = maxBufferSize,
        _fragmenter = Fragmenter(maxFrameSize: maxFrameSize),
        _maxMessageSize = maxMessageSize,
        _reportFault = reportFault,
        _onConnectionLost = onConnectionLost,
        _messages = StreamController<Message>.broadcast();

  final String _name;
  final HandshakeGate _handshake;
  final ConnectionStatus Function() _status;
  final void Function(ConnectionStatus status) _updateStatus;
  final bool Function() _isUnsupported;
  final Transport Function() _transportFactory;
  final CompressedCodec<Message> _codec;
  final MessageTypeValue _openingType;
  final Future<bool> Function() _open;
  final Future<bool> Function() _reconnect;
  final Future<void> Function() _ping;
  final void Function() _onConnected;
  final void Function() _onDisconnected;
  final Duration Function(int attempts) _reconnectDelay;
  final int? _maxReconnectAttempts;
  final Duration _pingInterval;
  final Duration _pingTimeout;
  final int _maxBufferSize;
  final Fragmenter _fragmenter;
  final int _maxMessageSize;
  final void Function(SyncFault fault) _reportFault;
  final void Function()? _onConnectionLost;
  final StreamController<Message> _messages;

  Transport? _transport;
  OutboundQueue? _outboundQueue;
  FragmentReassembler? _reassembler;
  int _reconnectAttempts = 0;
  bool _isReconnecting = false;
  bool _wantsConnection = false;
  int _connectGeneration = 0;
  Timer? _pingTimer;
  DateTime? _lastPongAt;
  DateTime? _uploadDoneBy;
  bool _peerAcceptsFragments = false;

  // The slowest upload a large message is given time for, in bytes per
  // second.
  static const int _minUploadRate = 64 * 1024;

  /// The session id the peer assigned on the open, `null` once disconnected.
  String? sessionId;

  /// The decoded incoming messages.
  Stream<Message> get messages => _messages.stream;

  /// Opens a new transport and runs the opening exchange.
  ///
  /// Returns `true` once connected. A failure starts the reconnect loop.
  Future<bool> connect() async {
    _wantsConnection = true;

    if (_status().isConnected) {
      return true;
    }

    // The server has already refused this build. Connecting again would only
    // earn the same refusal.
    if (_isUnsupported()) {
      return false;
    }

    if (_handshake.inProgress) {
      return _handshake.pending!;
    }

    final generation = _connectGeneration;
    try {
      await tryCatchIgnore(() async {
        await _transport?.close();
      });
      if (generation != _connectGeneration) {
        return false;
      }

      final transport = _transportFactory();
      _transport = transport;
      _outboundQueue?.close();
      _outboundQueue = OutboundQueue(
        onSend: transport.send,
        maxBufferSize: _maxBufferSize,
      );
      _reassembler = FragmentReassembler(maxMessageSize: _maxMessageSize);
      _peerAcceptsFragments = false;
      _uploadDoneBy = null;

      _updateStatus(
        _status().isDisconnected
            ? ConnectionStatus.connecting
            : ConnectionStatus.reconnecting,
      );

      _transport!.incoming.listen(
        _handleIncomingData,
        onError: (dynamic error, _) {
          _handleTransportError(error);
        },
      );

      final connected = await _open();
      // `disconnect` or `dispose` ran during the handshake and closed this
      // transport.
      if (generation != _connectGeneration) {
        return false;
      }
      if (connected) {
        // Seed liveness so a fresh connection is not immediately judged dead.
        _lastPongAt = DateTime.now();
        _startPingTimer();
        _updateStatus(ConnectionStatus.connected);
        _onConnected();
      } else {
        _retryFailedConnect();
      }

      return connected;
    } catch (e) {
      if (generation != _connectGeneration) {
        return false;
      }
      _updateStatus(ConnectionStatus.error);
      _retryFailedConnect();
      return false;
    }
  }

  void _retryFailedConnect() {
    if (_isReconnecting || !_wantsConnection || _isUnsupported()) {
      return;
    }
    unawaited(_attemptReconnect());
  }

  /// Closes the transport and stops the reconnect loop.
  Future<void> disconnect() async {
    _wantsConnection = false;
    _connectGeneration++;
    _stopPingTimer();

    if (_transport == null) {
      // No transport was ever opened, but a failed first connect can have
      // left the status on reconnecting.
      _updateStatus(ConnectionStatus.disconnected);
      return;
    }

    _onConnectionLost?.call();

    await tryCatchIgnore(() async {
      await _transport!.close();
    });
    _transport = null;
    sessionId = null;
    _lastPongAt = null;
    _uploadDoneBy = null;
    _outboundQueue?.close();
    _outboundQueue = null;
    _reassembler = null;
    _peerAcceptsFragments = false;

    _onDisconnected();

    _updateStatus(ConnectionStatus.disconnected);
  }

  /// Encodes [message] and queues it on the transport.
  ///
  /// Throws [StateError] when disconnected, or when the opening exchange is
  /// not done and [message] is neither of the opening type nor a pong. A
  /// failed send is rethrown, after it starts the reconnect loop when
  /// [attemptReconnect] is `true`.
  Future<void> send(
    Message message, {
    required bool attemptReconnect,
  }) async {
    if (_status().isDisconnected || _transport == null) {
      throw StateError('Client not connected');
    }

    final isOpeningOrPong =
        message.type == _openingType || message.type == MessageType.pong;

    if (!isOpeningOrPong && !await _handshake.completed) {
      throw StateError('Handshake not completed');
    }

    final data = _codec.encode(message);

    // ignore: prefer_asserts_with_message assert function
    assert(() {
      if (data == null) {
        throw StateError(
          '[$_name] cannot send a message of type ${message.type}'
          ' that cannot be encoded.'
          ' Have you added the plugin to the client?'
          '\nMessage: $message',
        );
      }
      return true;
    }());

    if (data == null) {
      return;
    }

    if (!_fragmenter.fits(data)) {
      _noteUpload(data.length);
    }

    final queue = _outboundQueue;
    try {
      await (queue != null
          ? _fragmenter.enqueue(
              queue,
              message: message,
              frame: data,
              codec: _codec,
              peerAcceptsFragments: _peerAcceptsFragments,
            )
          : _transport!.send(data));

      if (await _handshake.completed) {
        _updateStatus(ConnectionStatus.connected);
      }
    } catch (e) {
      // A send on a transport already replaced fails with it, and is no news
      // about the current one.
      if (identical(queue, _outboundQueue)) {
        _handleTransportError(
          e,
          attemptReconnect: attemptReconnect,
        );
      }
      rethrow;
    }
  }

  /// Delays the pong timeout by the time [bytes] take at [_minUploadRate].
  ///
  /// A transport may take a frame at once and upload it later. The ping sent
  /// after a large message waits behind it, and so does its pong.
  void _noteUpload(int bytes) {
    final now = DateTime.now();
    final doneBy = _uploadDoneBy;
    final start = doneBy != null && doneBy.isAfter(now) ? doneBy : now;
    final micros = bytes * Duration.microsecondsPerSecond ~/ _minUploadRate;
    _uploadDoneBy = start.add(Duration(microseconds: micros));
  }

  /// Records that the peer is alive.
  void recordPong() {
    _lastPongAt = DateTime.now();
  }

  /// Ends [messages].
  void dispose() {
    unawaited(_messages.close());
  }

  void _handleIncomingData(List<int> data) {
    // The client may be disposed (or reconnecting) while a frame is still in
    // flight from the transport. Dropping it is expected teardown behavior,
    // not an error, so bail out before decoding or asserting.
    if (_messages.isClosed) {
      return;
    }

    var frame = data;
    Message? message;
    try {
      message = _codec.decode(frame);
    } catch (_) {
      // Undecodable frame: drop it and keep processing later frames.
      return;
    }

    if (message is FragmentMessage) {
      // A long transfer must not trip the pong timeout, nor the handshake
      // timeout when it carries the opening reply.
      recordPong();
      _handshake.progress();

      final reassembler = _reassembler;
      if (reassembler == null) {
        return;
      }

      final ({List<int> frame, Message? message})? joined;
      try {
        joined = reassembler.join(message, _codec);
      } on FragmentReassemblyException catch (e, stackTrace) {
        if (e.tooLarge && _handshake.inProgress) {
          _stopOnOversizedOpening(e, stackTrace);
          return;
        }
        _reportFault(
          SyncFault(
            reason: 'join a fragmented message',
            error: e,
            stackTrace: stackTrace,
          ),
        );
        return;
      }
      if (joined == null) {
        return;
      }

      frame = joined.frame;
      message = joined.message;
    }

    // ignore: prefer_asserts_with_message assert function
    assert(() {
      if (message == null) {
        // Read from the decompressed frame: the type is a JSON field, and a
        // compressed frame hides it exactly when this message is needed.
        final decompressed = _codec.tryFrameOf(frame);
        final type = Message.getTypeOrNull(decompressed);

        // Quiet for a frame this build was never meant to read: one from a
        // plugin it does not have, or bytes with no type to read at all. The
        // server answers those with silence too — a peer set up differently
        // is not a fault. What is left is a frame of the protocol itself.
        if (type == null || type >= MessageTypeValue.firstPluginValue) {
          return true;
        }

        throw StateError(
          '[$_name] received a message of type $type'
          ' that cannot be decoded.'
          ' Have you added the plugin to the client?'
          '\nFrame: ${decompressed.join(', ')}',
        );
      }
      return true;
    }());

    // After the join: a large opening reply arrives in fragments.
    if (message case final OpeningMessage opening) {
      _peerAcceptsFragments = opening.acceptsFragments;
    }

    if (message != null) {
      _messages.add(message);
    }
  }

  /// Stops for good: the peer's opening reply is larger than
  /// `maxMessageSize`, and every reconnect would download it again.
  void _stopOnOversizedOpening(
    FragmentReassemblyException error,
    StackTrace stackTrace,
  ) {
    _wantsConnection = false;
    _reportFault(
      SyncFault(
        reason: 'The opening reply of the other side is larger than '
            'maxMessageSize ($_maxMessageSize bytes): raise maxMessageSize',
        error: error,
        stackTrace: stackTrace,
      ),
    );
    _updateStatus(ConnectionStatus.error);
    _outboundQueue?.close();
    _handshake.reset();
    final transport = _transport;
    unawaited(tryCatchIgnore(() => transport?.close()));
  }

  void _handleTransportError(
    dynamic error, {
    bool attemptReconnect = true,
  }) {
    if (_handshake.isActive) {
      _handshake.reset();
    }

    _onConnectionLost?.call();
    _outboundQueue?.close();

    // on reconnecting if an error occurs do not update the status
    // to error, because the reconnect will handle it.
    if (!_isReconnecting) {
      _updateStatus(ConnectionStatus.error);
    }
    if (attemptReconnect && !_isUnsupported()) {
      unawaited(_attemptReconnect());
    }
  }

  Future<void> _attemptReconnect() async {
    if (_isReconnecting || !_wantsConnection || _isUnsupported()) {
      return;
    }

    _isReconnecting = true;

    final maxAttempts = _maxReconnectAttempts;
    if (maxAttempts != null && _reconnectAttempts >= maxAttempts) {
      _updateStatus(ConnectionStatus.error);
      _isReconnecting = false;
      return;
    }

    final delay = _reconnectDelay(_reconnectAttempts);
    _reconnectAttempts++;
    _updateStatus(ConnectionStatus.reconnecting);

    await Future<void>.delayed(delay);

    // `disconnect` or `dispose` ran while this waited.
    if (!_wantsConnection) {
      _isReconnecting = false;
      return;
    }

    try {
      final success = await _reconnect();
      if (success) {
        _reconnectAttempts = 0;
      }
    } finally {
      _isReconnecting = false;
    }

    if (!_status().isConnected) {
      unawaited(_attemptReconnect());
    }
  }

  void _startPingTimer() {
    _stopPingTimer();
    _pingTimer = Timer.periodic(
      _pingInterval,
      (_) => _sendPing(),
    );
  }

  void _stopPingTimer() {
    _pingTimer?.cancel();
    _pingTimer = null;
  }

  /// The time an upload still in progress after [lastPongAt] adds to the
  /// pong timeout: at most nine more timeouts, so a dead link still ends.
  Duration _uploadGrace(DateTime lastPongAt) {
    final doneBy = _uploadDoneBy;
    if (doneBy == null || !doneBy.isAfter(lastPongAt)) {
      return Duration.zero;
    }
    final grace = doneBy.difference(lastPongAt);
    final bound = _pingTimeout * 9;
    return grace < bound ? grace : bound;
  }

  Future<void> _sendPing() async {
    if (_status().isDisconnected) {
      return;
    }

    final lastPongAt = _lastPongAt;
    if (lastPongAt != null &&
        DateTime.now().difference(lastPongAt) >
            _pingTimeout + _uploadGrace(lastPongAt)) {
      _handleTransportError(
        TimeoutException('No pong received within $_pingTimeout'),
      );
      return;
    }

    await tryCatchIgnore(_ping);
  }
}
