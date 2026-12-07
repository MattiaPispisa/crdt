// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/handshake_gate.dart';
import 'package:crdt_lf_sync/src/common/client/incompatibility.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/fragment.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_authenticator.dart';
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
  /// {@macro sync_limits}
  PeerLink({
    required TransportConnection connection,
    required this.document,
    PeerAuthenticator? authenticator,
    DocumentCapabilities? capabilities,
    Compressor? compressor,
    Duration? handshakeTimeout,
    Duration? pingInterval,
    Duration? pingTimeout,
    int? maxBufferSize,
    int? maxFrameSize,
    int? maxMessageSize,
  })  : _connection = connection,
        _authenticator = authenticator ?? const NoPeerAuthenticator(),
        _declaredCapabilities = capabilities,
        _codec = CompressedCodec<Message>(
          JsonMessageCodec<Message>(
            toJson: (message) => message.toJson(),
            fromJson: (json) =>
                PeerMessage.fromJson(json) ?? Message.fromJson(json),
          ),
          compressor: compressor ?? NoCompression.instance,
        ),
        _handshakeTimeout = handshakeTimeout ?? Protocol.handshakeTimeout,
        _pingInterval = pingInterval ?? Protocol.pingInterval,
        _pingTimeout = pingTimeout ?? Protocol.pingTimeout,
        _fragmenter =
            Fragmenter(maxFrameSize: maxFrameSize ?? Protocol.maxFrameSize),
        _reassembler = FragmentReassembler(
          maxMessageSize: maxMessageSize ?? Protocol.maxMessageSize,
        ),
        _gate = HandshakeGate(),
        _faults = StreamController<SyncFault>.broadcast(),
        _done = Completer<void>(),
        _inbox = Future<void>.value() {
    _queue = OutboundQueue(
      onSend: connection.send,
      maxBufferSize: maxBufferSize ?? Protocol.maxBufferSize,
    );
  }

  /// The document this link syncs.
  final CRDTDocument document;

  final TransportConnection _connection;
  final PeerAuthenticator _authenticator;
  final DocumentCapabilities? _declaredCapabilities;
  final CompressedCodec<Message> _codec;
  final Duration _handshakeTimeout;
  final Duration _pingInterval;
  final Duration _pingTimeout;
  final Fragmenter _fragmenter;
  final FragmentReassembler _reassembler;
  final HandshakeGate _gate;
  final StreamController<SyncFault> _faults;
  final Completer<void> _done;
  late final OutboundQueue _queue;

  // Incoming messages are handled one at a time, in order, behind this.
  Future<void> _inbox;

  PeerLinkState _state = PeerLinkState.idle;
  PeerId? _remotePeer;
  SyncFault? _lastFault;
  SyncIncompatibility? _incompatibility;
  ErrorMessage? _refusal;
  bool _peerAcceptsFragments = false;
  StreamSubscription<List<int>>? _incoming;
  StreamSubscription<Change>? _localChanges;
  Timer? _pingTimer;
  DateTime _lastActivity = DateTime.now();
  bool _stateInFlight = false;
  String? _sentSnapshotId;

  /// The current state.
  PeerLinkState get state => _state;

  /// The other peer, once its hello arrived.
  PeerId? get remotePeer => _remotePeer;

  /// Completes when the link is closed.
  Future<void> get done => _done.future;

  /// What this link could not take in from the other peer, and the messages
  /// of this peer that the other dropped. The link stays open.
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
    _lastActivity = DateTime.now();
    _incoming = _connection.incoming.listen(
      _receive,
      onError: (Object _) => unawaited(_close()),
      onDone: () => unawaited(_close()),
    );
    _localChanges = document.localChanges.listen(_sendLocalChange);

    String? credentials;
    try {
      credentials = await _authenticator.credentials(
        documentId: document.documentId,
        peerId: document.peerId,
      );
    } catch (error, stackTrace) {
      _reportFault('prepare the hello credentials', error, stackTrace);
      await _close();
      return false;
    }
    if (_state != PeerLinkState.opening) {
      return false;
    }

    final hello = PeerHelloMessage(
      documentId: document.documentId,
      author: document.peerId,
      versionVector: document.getVersionVector(),
      capabilities: _statedCapabilities,
      acceptsFragments: true,
      auth: credentials,
    );

    final opened = await _gate.perform(
      send: () {
        final sent = _send(hello);
        helloQueued.complete();
        return sent;
      },
      timeout: _handshakeTimeout,
    );

    if (!opened || _state != PeerLinkState.open) {
      await _close();
      return false;
    }
    return true;
  }

  /// Closes the link and the connection.
  Future<void> close() => _close();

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
    _lastActivity = DateTime.now();

    Message? message;
    try {
      message = _codec.decode(data);
      if (message is FragmentMessage) {
        final joined = _reassembler.join(message, _codec);
        if (joined == null) {
          return;
        }
        message = joined.message;
      }
    } on FragmentReassemblyException catch (error, stackTrace) {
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
    } catch (error, stackTrace) {
      _reportFault('read a frame from the peer', error, stackTrace);
      return;
    }

    if (message == null) {
      _reportFault(
        'read a frame from the peer',
        StateError('[PeerLink] the frame is not a peer message'),
      );
      return;
    }

    final received = message;
    _inbox = _inbox.then((_) => _handle(received));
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
          _importState(state);
        case final PeerChangeMessage change:
          _applyChange(change.change);
      }
    } catch (error, stackTrace) {
      _reportFault('handle a message of the peer', error, stackTrace);
    }
  }

  Future<void> _handleHello(PeerHelloMessage hello) async {
    if (_state != PeerLinkState.opening) {
      return;
    }
    _peerAcceptsFragments = hello.acceptsFragments;
    _remotePeer = hello.author;

    final version = hello.protocolVersion;
    if (version > Protocol.protocolVersion) {
      // This peer is the older one: it must update.
      _incompatibility ??= SyncIncompatibility(
        code: Protocol.errorUnsupportedProtocolVersion,
        message: 'The peer speaks protocol version $version, '
            'this peer speaks ${Protocol.protocolVersion}.',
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

    bool accepted;
    try {
      accepted = await _authenticator.accept(
        documentId: document.documentId,
        peerId: hello.author,
        credentials: hello.auth,
      );
    } catch (error, stackTrace) {
      _reportFault('authenticate the peer', error, stackTrace);
      accepted = false;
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
    unawaited(_sendState(hello.versionVector));
  }

  Future<void> _handleError(ErrorMessage error) async {
    if (SyncIncompatibility.isTerminalCode(error.code)) {
      _incompatibility ??=
          SyncIncompatibility(code: error.code, message: error.message);
    }
    if (PeerProtocol.refusalErrors.contains(error.code)) {
      _refusal ??= error;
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
          responseTimestamp: DateTime.now().millisecondsSinceEpoch,
        ),
      ),
    );

    final versionVector = ping.versionVector;
    // An answer still on its way would be sent again.
    if (_state == PeerLinkState.open &&
        versionVector != null &&
        !_stateInFlight) {
      unawaited(_sendState(versionVector));
    }
  }

  /// Sends what a peer at [remote] lacks, if anything.
  Future<void> _sendState(VersionVector remote) async {
    final changes = document.exportChangesNewerThan(remote);
    var snapshot = _snapshotFor(remote);
    // A snapshot the peer could not merge would fail again: once per link.
    if (snapshot != null && snapshot.id == _sentSnapshotId) {
      snapshot = null;
    }
    if (snapshot == null && changes.isEmpty) {
      return;
    }
    _sentSnapshotId = snapshot?.id ?? _sentSnapshotId;

    _stateInFlight = true;
    try {
      await _send(
        PeerStateMessage(
          documentId: document.documentId,
          snapshot: snapshot,
          changes: changes,
        ),
      );
    } finally {
      _stateInFlight = false;
    }
  }

  /// The snapshot, when a peer at [remote] lacks changes it covers.
  Snapshot? _snapshotFor(VersionVector remote) {
    // Sent even when the log may still hold those changes: that cannot be
    // told, since a change written after a prune has no deps on the pruned
    // ones.
    final snapshot = document.snapshot;
    if (snapshot == null ||
        remote.isStrictlyNewerOrEqualThan(snapshot.versionVector)) {
      return null;
    }
    return snapshot;
  }

  void _importState(PeerStateMessage message) {
    try {
      document.import(
        snapshot: message.snapshot,
        changes: message.changes,
        merge: true,
        pruneHistory: false,
      );
    } on ConcurrentSnapshotException catch (error, stackTrace) {
      _reportFault(
        'The peer holds a snapshot concurrent with this one: a document '
        'synced peer to peer must not prune its history',
        error,
        stackTrace,
      );
    } catch (error, stackTrace) {
      _reportFault(
        'Could not import the state the peer sent',
        error,
        stackTrace,
      );
    }
  }

  void _applyChange(Change change) {
    try {
      document.applyChange(change);
    } on CausallyNotReadyException {
      // A gap: the next ping shows it and the peer sends what is missing.
    } on MissingDependencyException {
      // Same as above.
    } catch (error, stackTrace) {
      _reportFault(
        'Could not apply change ${change.id} from the peer',
        error,
        stackTrace,
      );
    }
  }

  void _sendLocalChange(Change change) {
    if (_state != PeerLinkState.open) {
      return;
    }
    unawaited(
      _send(
        PeerChangeMessage(documentId: document.documentId, change: change),
      ),
    );
  }

  void _ping() {
    if (_state != PeerLinkState.open) {
      return;
    }
    if (DateTime.now().difference(_lastActivity) > _pingTimeout) {
      unawaited(_close());
      return;
    }
    unawaited(
      _send(
        Message.ping(
          documentId: document.documentId,
          timestamp: DateTime.now().millisecondsSinceEpoch,
          versionVector: document.getVersionVector(),
        ),
      ),
    );
  }

  /// Queues [message]; a failed send closes the link.
  Future<void> _send(Message message) async {
    if (_state == PeerLinkState.closed) {
      return;
    }
    try {
      final frame = _codec.encode(message)!;
      await _fragmenter.enqueue(
        _queue,
        message: message,
        frame: frame,
        codec: _codec,
        peerAcceptsFragments: _peerAcceptsFragments,
      );
    } catch (_) {
      await _close();
    }
  }

  /// Tells the peer [code] and closes the link.
  Future<void> _refuse({required String code, required String reason}) async {
    final error = ErrorMessage(
      documentId: document.documentId,
      code: code,
      message: reason,
    );
    _refusal ??= error;
    await _send(error);
    await _close();
  }

  void _reportFault(String reason, Object error, [StackTrace? stackTrace]) {
    final fault =
        SyncFault(reason: reason, error: error, stackTrace: stackTrace);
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
    _queue.close();
    await _localChanges?.cancel();
    await _incoming?.cancel();
    await tryCatchIgnore(_connection.close);
    unawaited(_faults.close());
    _done.complete();
  }
}
