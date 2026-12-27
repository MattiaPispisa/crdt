// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/handshake_gate.dart';
import 'package:crdt_lf_sync/src/common/client/incompatibility.dart';
import 'package:crdt_lf_sync/src/common/client/plugin_guard.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/frame_channel.dart';
import 'package:crdt_lf_sync/src/common/common/message.dart'
    show MessageUrgency;
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/common/plugin/client.dart';
import 'package:crdt_lf_sync/src/common/plugin/common.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_authenticator.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_sync_manager.dart';
import 'package:crdt_lf_sync/src/peer/common/common.dart';

/// The state of a [PeerLink].
enum PeerLinkState {
  /// Built, [PeerLink.open] not called yet.
  idle,

  /// Hello sent, waiting for the other peer's hello.
  opening,

  /// Both hellos exchanged: changes flow.
  open,

  /// Closed for good.
  closed,
}

/// Syncs a [CRDTDocument] with one other peer over one
/// [TransportConnection].
///
/// Both peers send a hello; each checks the other's and sends it what it
/// lacks. Then each sends the changes its document writes, never the ones it
/// received, and answers a ping that shows a gap with the missing changes.
class PeerLink {
  /// Syncs [document] over [connection].
  ///
  /// [authenticator] proves this peer and checks the other one; by default
  /// it accepts every peer. [capabilities] states what this build reads: one
  /// passed here is complete, else it is derived from [document].
  ///
  /// The [plugins] get the plugin messages of the other peer, and their codecs
  /// read and write them. The link does not attach or dispose them. [onOpen]
  /// runs when the link opens, with the other peer.
  ///
  /// {@macro sync_limits}
  PeerLink({
    required TransportConnection connection,
    required this.document,
    this.expectedPeer,
    PeerAuthenticator? authenticator,
    DocumentCapabilities? capabilities,
    Compressor? compressor,
    Duration? handshakeTimeout,
    Duration? pingInterval,
    Duration? pingTimeout,
    int? maxBufferSize,
    int? maxFrameSize,
    int? maxMessageSize,
    List<ClientSyncPlugin>? plugins,
    void Function(PeerId peer)? onOpen,
  })  : _connection = connection,
        _authenticator = authenticator ?? const NoPeerAuthenticator(),
        _declaredCapabilities = capabilities,
        _plugins = List.unmodifiable(plugins ?? const <ClientSyncPlugin>[]),
        _onOpen = onOpen,
        _codec = CompressedCodec<Message>(
          PluginAwareMessageCodec.fromPlugins(
            plugins: plugins ?? const [],
            defaultCodec: JsonMessageCodec<Message>(
              toJson: (message) => message.toJson(),
              fromJson: (json) =>
                  PeerMessage.fromJson(json) ?? Message.fromJson(json),
            ),
          ),
          compressor: compressor ?? NoCompression.instance,
        ),
        _handshakeTimeout = handshakeTimeout ?? Protocol.handshakeTimeout,
        _pingInterval = pingInterval ?? Protocol.pingInterval,
        _channel = FrameChannel(
          onSend: connection.send,
          timeout: pingTimeout ?? Protocol.pingTimeout,
          maxBufferSize: maxBufferSize ?? Protocol.maxBufferSize,
          maxFrameSize: maxFrameSize ?? Protocol.maxFrameSize,
          maxMessageSize: maxMessageSize ?? Protocol.maxMessageSize,
          peerJoinsFragments: true,
        ),
        _gate = HandshakeGate(),
        _faults = StreamController<SyncFault>.broadcast(),
        _done = Completer<void>(),
        _inbox = Future<void>.value() {
    _syncManager = PeerSyncManager(
      document: document,
      send: _send,
      reportFault: _reportFault,
      refuse: _refuse,
    );
  }

  /// The document this link syncs.
  final CRDTDocument document;

  /// The only peer this link accepts; `null` accepts any peer.
  final PeerId? expectedPeer;

  final TransportConnection _connection;
  final PeerAuthenticator _authenticator;
  final DocumentCapabilities? _declaredCapabilities;
  final List<ClientSyncPlugin> _plugins;
  final void Function(PeerId peer)? _onOpen;
  final CompressedCodec<Message> _codec;
  final Duration _handshakeTimeout;
  final Duration _pingInterval;
  final FrameChannel _channel;
  final HandshakeGate _gate;
  final StreamController<SyncFault> _faults;
  final Completer<void> _done;
  late final PeerSyncManager _syncManager;

  // Incoming messages are handled one at a time, in order, behind this.
  Future<void> _inbox;

  PeerLinkState _state = PeerLinkState.idle;
  PeerId? _remotePeer;
  SyncFault? _lastFault;
  SyncIncompatibility? _incompatibility;
  ErrorMessage? _refusal;
  bool _refusalReported = false;
  bool _helloReceived = false;
  StreamSubscription<List<int>>? _incoming;
  Timer? _pingTimer;

  /// The current state.
  PeerLinkState get state => _state;

  /// The other peer, once its hello arrived.
  PeerId? get remotePeer => _remotePeer;

  /// Completes when the link is closed.
  Future<void> get done => _done.future;

  /// The failures of this link. Some of them close it. See [SyncFault].
  Stream<SyncFault> get faults => _faults.stream;

  /// The last fault, `null` while there has been none.
  SyncFault? get lastFault => _lastFault;

  /// Why this peer cannot sync with the other one until it is updated, `null`
  /// while it can.
  SyncIncompatibility? get incompatibility => _incompatibility;

  /// The error, sent or received, that closed the link; `null` while none.
  ErrorMessage? get refusal => _refusal;

  /// Sends the hello and waits for the other peer's one.
  ///
  /// Returns `true` once the other peer is accepted. On a refusal, a timeout
  /// or a lost connection the link closes and this returns `false`. Call it
  /// once, as soon as the connection exists.
  Future<bool> open() async {
    if (_state != PeerLinkState.idle) {
      throw StateError('[PeerLink] open() can run only once.');
    }
    _state = PeerLinkState.opening;

    // The other peer's messages wait until this hello is queued, so it always
    // goes before anything this peer answers.
    final helloQueued = Completer<void>();
    _inbox = helloQueued.future;
    _channel.touch();
    _incoming = _connection.incoming.listen(
      _receive,
      onError: (Object error, StackTrace stackTrace) => unawaited(
        _fail('The connection to $_peerLabel was lost', error, stackTrace),
      ),
      onDone: _onConnectionDone,
    );
    _syncManager.start();

    final PeerHelloMessage hello;
    final List<int> data;
    try {
      final credentials = await _authenticator.credentials(
        PeerAuthContext(
          documentId: document.documentId,
          localPeer: document.peerId,
          remotePeer: expectedPeer,
        ),
      );
      hello = PeerHelloMessage(
        documentId: document.documentId,
        author: document.peerId,
        versionVector: document.getVersionVector(),
        capabilities: _statedCapabilities,
        auth: credentials,
        maxMessageSize: _channel.maxMessageSize,
      );
      data = _codec.encode(hello)!;
    } catch (error, stackTrace) {
      _reportFault(
        'prepare the hello and its credentials',
        error,
        stackTrace,
        SyncFaultKind.connection,
      );
      await _close();
      return false;
    }
    if (_state != PeerLinkState.opening) {
      return false;
    }

    final opened = await _gate.perform(
      send: () {
        final sent = _sendFrame(data, urgent: hello.isUrgent);
        helloQueued.complete();
        return sent;
      },
      timeout: _handshakeTimeout,
    );

    if (!opened && _gate.timedOut) {
      await _fail(
        'The link to $_peerLabel did not open',
        TimeoutException('[PeerLink] the handshake timed out'),
        StackTrace.current,
      );
      return false;
    }
    if (!opened || _state != PeerLinkState.open) {
      await _close();
      return false;
    }
    return true;
  }

  /// Sends [message] to the other peer; does nothing unless the link is open.
  ///
  /// A plugin message needs its plugin in the link. A message with no codec is
  /// dropped, reported on [faults], and fails an assert. What a codec throws
  /// is reported and rethrown. A send that fails on a live connection closes
  /// the link.
  Future<void> sendMessage(Message message) async {
    if (_state != PeerLinkState.open) {
      return;
    }

    final List<int>? data;
    try {
      data = _codec.encode(message);
    } catch (error, stackTrace) {
      _reportEncodeFault(message, error, stackTrace);
      rethrow;
    }

    if (data == null) {
      final error = StateError(
        '[PeerLink] cannot send a message of type ${message.type}'
        ' that cannot be encoded.'
        ' Have you added the plugin to the client?',
      );
      _reportEncodeFault(message, error, StackTrace.current);

      // ignore: prefer_asserts_with_message assert function
      assert(() {
        throw error;
      }());
      return;
    }
    await _sendFrame(data, urgent: message.isUrgent);
  }

  /// Closes the link and the connection.
  Future<void> close() => _close();

  String get _peerLabel {
    final peer = _remotePeer ?? expectedPeer;
    return peer == null ? 'the peer' : 'the peer $peer';
  }

  void _onConnectionDone() {
    if (_state != PeerLinkState.opening) {
      // The peer left.
      unawaited(_close());
      return;
    }
    unawaited(
      _fail(
        'The connection to $_peerLabel closed before the link opened',
        const TransportClosedException(),
        StackTrace.current,
      ),
    );
  }

  SyncCapabilities? get _statedCapabilities {
    final declared = _declaredCapabilities;
    final stated = declared == null
        ? document.describeBuildCapabilities()
        : DocumentCapabilities({
            ...CRDTDocument.builtInCapabilities.byHandlerType,
            ...declared.byHandlerType,
          });
    if (stated.isEmpty) {
      return null;
    }
    return SyncCapabilities(stated, complete: declared != null);
  }

  void _receive(List<int> data) {
    if (_state == PeerLinkState.closed) {
      return;
    }

    final List<int>? frame;
    try {
      frame = _channel.receive(data);
    } on FragmentReassemblyException catch (error, stackTrace) {
      if (error.tooLarge && !_helloReceived) {
        _refuseLargeHello(error, stackTrace);
        return;
      }
      _reportFault('join a fragmented message', error, stackTrace);
      unawaited(
        _send(
          Message.error(
            documentId: document.documentId,
            code: error.tooLarge
                ? Protocol.errorMessageTooLarge
                : Protocol.errorInvalidMessage,
            message: error.message,
          ),
        ),
      );
      return;
    }
    if (frame == null) {
      // A long transfer must not trip the handshake timeout when it carries
      // the hello.
      _gate.progress();
      return;
    }

    final Message? message;
    try {
      message = _codec.decode(frame);
    } catch (error, stackTrace) {
      _reportFault('read a frame from the peer', error, stackTrace);
      return;
    }

    if (message == null) {
      final type = Message.getTypeOrNull(_codec.tryFrameOf(frame));
      if (type != null && type >= MessageTypeValue.firstPluginValue) {
        // From a plugin this peer does not have.
        return;
      }
      _reportFault(
        'read a frame from the peer',
        StateError('[PeerLink] the frame is not a peer message'),
        StackTrace.current,
      );
      return;
    }

    if (message is PeerHelloMessage) {
      _helloReceived = true;
    }
    if (message is ErrorMessage &&
        PeerProtocol.refusalErrors.contains(message.code)) {
      // Not behind the inbox: the connection can close while an `accept`
      // still holds it.
      _recordRefusal(message);
    }

    final received = message;
    _inbox = _inbox.then((_) => _handle(received));
  }

  /// Refuses the peer: each new link would download its hello again.
  void _refuseLargeHello(
    FragmentReassemblyException error,
    StackTrace stackTrace,
  ) {
    final max = _channel.maxMessageSize;
    unawaited(
      _refuse(
        code: PeerProtocol.errorHelloTooLarge,
        reason: 'The hello is larger than the maxMessageSize of '
            '${document.peerId}, $max bytes.',
        cause: SyncFault(
          reason: 'The hello of the peer is larger than maxMessageSize '
              '($max bytes): raise maxMessageSize',
          error: error,
          stackTrace: stackTrace,
          kind: SyncFaultKind.refusal,
        ),
      ),
    );
  }

  Future<void> _handle(Message message) async {
    if (_state == PeerLinkState.closed) {
      return;
    }

    try {
      switch (message) {
        case final PeerHelloMessage hello:
          await _handleHello(hello);
        case final ErrorMessage error:
          await _handleError(error);
        case final PingMessage ping:
          _handlePing(ping);
        case PongMessage():
          // The frame itself is the sign of life.
          break;
        case _
            when _state != PeerLinkState.open ||
                message.documentId != document.documentId:
          break;
        case final PeerStateMessage state:
          await _syncManager.importState(state);
        case final PeerChangeMessage change:
          _syncManager.applyChange(change.change);
        case _ when message.type.value >= MessageTypeValue.firstPluginValue:
          for (final plugin in _plugins) {
            guardPlugin(
              plugin,
              (plugin) => plugin.onMessage(message),
              reportFault: _addFault,
            );
          }
      }
    } catch (error, stackTrace) {
      _reportFault('handle a message of the peer', error, stackTrace);
    }
  }

  Future<void> _handleHello(PeerHelloMessage hello) async {
    if (_state != PeerLinkState.opening) {
      return;
    }
    _remotePeer = hello.author;

    final version = hello.protocolVersion;
    if (version > Protocol.protocolVersion) {
      // This peer is the older one: it must update.
      final incompatibility = _incompatibility ??= SyncIncompatibility(
        code: Protocol.errorUnsupportedProtocolVersion,
        message: 'The peer speaks protocol version $version, '
            'this peer speaks ${Protocol.protocolVersion}.',
      );
      _reportRefusal(
        SyncFault(
          reason: '$_peerLabel speaks a newer protocol version',
          error: incompatibility,
          kind: SyncFaultKind.refusal,
        ),
      );
      return _close();
    }
    if (version < Protocol.protocolVersion) {
      return _refuse(
        code: Protocol.errorUnsupportedProtocolVersion,
        reason: 'The peer speaks protocol version $version, '
            'this peer speaks ${Protocol.protocolVersion}.',
      );
    }

    if (hello.documentId != document.documentId) {
      return _refuse(
        code: Protocol.errorDocumentNotFound,
        reason: 'This peer syncs ${document.documentId}, '
            'not ${hello.documentId}.',
      );
    }

    if (hello.author == document.peerId) {
      return _refuse(
        code: PeerProtocol.errorSamePeerId,
        reason: 'Both peers have the peer id ${document.peerId}.',
      );
    }

    final expected = expectedPeer;
    if (expected != null && hello.author != expected) {
      return _refuse(
        code: PeerProtocol.errorPeerRefused,
        reason: 'This connection is for the peer $expected.',
        cause: SyncFault(
          reason: 'check the peer of a link',
          error: StateError(
            '[PeerLink] the connection of $expected carries the peer '
            '${hello.author}',
          ),
          stackTrace: StackTrace.current,
          kind: SyncFaultKind.refusal,
        ),
      );
    }

    bool accepted;
    try {
      accepted = await _authenticator.accept(
        PeerAuthContext(
          documentId: document.documentId,
          localPeer: document.peerId,
          remotePeer: hello.author,
        ),
        hello.auth,
      );
    } catch (error, stackTrace) {
      // Not a refusal: the next dial may get an answer.
      _reportFault(
        'authenticate the peer',
        error,
        stackTrace,
        SyncFaultKind.connection,
      );
      return _close();
    }
    if (_state != PeerLinkState.opening) {
      return;
    }
    if (!accepted) {
      return _refuse(
        code: PeerProtocol.errorPeerRefused,
        reason: 'The peer ${hello.author} was refused.',
      );
    }

    final missing =
        hello.capabilities?.missingFrom(document.describeDataRequirements()) ??
            const <CapabilityMismatch>[];
    if (missing.isNotEmpty) {
      return _refuse(
        code: Protocol.errorUnsupportedClient,
        reason: 'The peer cannot read what this document holds: '
            '${missing.join(', ')}.',
      );
    }

    _state = PeerLinkState.open;
    _gate.succeed();
    _pingTimer = Timer.periodic(_pingInterval, (_) => _ping());
    _syncManager.onOpen(
      remotePeer: hello.author,
      versionVector: hello.versionVector,
      maxMessageSize: hello.maxMessageSize,
    );
    _onOpen?.call(hello.author);
  }

  /// Keeps why the peer refused this one, and tells a refused hello.
  void _recordRefusal(ErrorMessage error) {
    _refusal ??= error;
    if (SyncIncompatibility.isTerminalCode(error.code)) {
      _incompatibility ??=
          SyncIncompatibility(code: error.code, message: error.message);
    }
    _reportRefusal(
      SyncFault(
        reason: error.code == PeerProtocol.errorHelloTooLarge
            ? 'The hello of this peer is larger than the maxMessageSize of the '
                'other one: raise its maxMessageSize'
            : '$_peerLabel refused this peer',
        error: error,
        kind: SyncFaultKind.refusal,
      ),
    );
  }

  Future<void> _handleError(ErrorMessage error) async {
    if (PeerProtocol.refusalErrors.contains(error.code)) {
      return _close();
    }

    _reportFault('The peer reported an error', error);
  }

  void _handlePing(PingMessage ping) {
    unawaited(
      _send(
        Message.pong(
          documentId: document.documentId,
          originalTimestamp: ping.timestamp,
          responseTimestamp: clock.now().millisecondsSinceEpoch,
        ),
      ),
    );

    final versionVector = ping.versionVector;
    if (_state == PeerLinkState.open && versionVector != null) {
      _syncManager.onPing(versionVector);
    }
  }

  void _ping() {
    if (_state != PeerLinkState.open) {
      return;
    }
    if (_channel.isExpired) {
      unawaited(
        _fail(
          'The connection to $_peerLabel was lost',
          TimeoutException(
            '[PeerLink] nothing received for longer than the ping timeout',
          ),
          StackTrace.current,
        ),
      );
      return;
    }
    unawaited(
      _send(
        Message.ping(
          documentId: document.documentId,
          timestamp: clock.now().millisecondsSinceEpoch,
          versionVector: document.getVersionVector(),
        ),
      ),
    );
  }

  /// Queues [message]. The link closes when the message cannot be encoded, or
  /// the send fails on a live connection.
  Future<void> _send(Message message) async {
    if (_state == PeerLinkState.closed) {
      return;
    }
    final List<int> data;
    try {
      data = _codec.encode(message)!;
    } catch (error, stackTrace) {
      return _fail(
        'encode a message of type ${message.type} for $_peerLabel',
        error,
        stackTrace,
        SyncFaultKind.data,
      );
    }
    await _sendFrame(data, urgent: message.isUrgent);
  }

  Future<void> _sendFrame(List<int> data, {required bool urgent}) async {
    try {
      await _channel.send(data, urgent: urgent);
    } catch (error, stackTrace) {
      if (!_connection.isConnected) {
        // It is ending: `incoming` tells why, and closes the link.
        return;
      }
      await _fail('Could not send to $_peerLabel', error, stackTrace);
    }
  }

  /// Tells the peer [code] and closes the link. The fault is [cause], by
  /// default the error sent.
  Future<void> _refuse({
    required String code,
    required String reason,
    SyncFault? cause,
  }) async {
    final error = ErrorMessage(
      documentId: document.documentId,
      code: code,
      message: reason,
    );
    _refusal ??= error;
    _reportRefusal(
      cause ??
          SyncFault(
            reason: 'Refused $_peerLabel',
            error: error,
            kind: SyncFaultKind.refusal,
          ),
    );
    await _send(error);
    await _close();
  }

  /// Reports why the link fails, and closes it. After a refusal the failure is
  /// its consequence, and is not reported.
  Future<void> _fail(
    String reason,
    Object error,
    StackTrace stackTrace, [
    SyncFaultKind kind = SyncFaultKind.connection,
  ]) async {
    if (_refusal == null && _incompatibility == null) {
      _reportFault(reason, error, stackTrace, kind);
    }
    await _close();
  }

  /// Reports the first refusal, sent or received.
  void _reportRefusal(SyncFault fault) {
    if (_refusalReported) {
      return;
    }
    _refusalReported = true;
    _addFault(fault);
  }

  void _reportEncodeFault(
    Message message,
    Object error,
    StackTrace stackTrace,
  ) {
    _reportFault(
      'encode a message of type ${message.type}',
      error,
      stackTrace,
    );
  }

  void _reportFault(
    String reason,
    Object error, [
    StackTrace? stackTrace,
    SyncFaultKind kind = SyncFaultKind.data,
  ]) {
    _addFault(
      SyncFault(
        reason: reason,
        error: error,
        stackTrace: stackTrace,
        kind: kind,
      ),
    );
  }

  void _addFault(SyncFault fault) {
    if (_state == PeerLinkState.closed) {
      return;
    }
    _lastFault = fault;
    if (!_faults.isClosed) {
      _faults.add(fault);
    }
  }

  Future<void> _close() async {
    if (_state == PeerLinkState.closed) {
      return;
    }
    _state = PeerLinkState.closed;
    _gate.reset();
    _pingTimer?.cancel();
    _channel.close();
    await _syncManager.dispose();
    await _incoming?.cancel();
    await tryCatchIgnore(_connection.close);
    unawaited(_faults.close());
    _done.complete();
  }
}
