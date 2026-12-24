// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/handshake_gate.dart';
import 'package:crdt_lf_sync/src/common/client/incompatibility.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/frame_channel.dart';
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
  /// [authenticator] proves this peer and checks the other one; by default
  /// it accepts every peer. [capabilities] states what this build reads, as
  /// on `CRDTSocketClient`: one passed here is complete, else it is derived
  /// from [document].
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
        _inbox = Future<void>.value();

  /// The document this link syncs.
  final CRDTDocument document;

  /// The only peer this link accepts; `null` accepts any peer.
  final PeerId? expectedPeer;

  final TransportConnection _connection;
  final PeerAuthenticator _authenticator;
  final DocumentCapabilities? _declaredCapabilities;
  final CompressedCodec<Message> _codec;
  final Duration _handshakeTimeout;
  final Duration _pingInterval;
  final FrameChannel _channel;
  final HandshakeGate _gate;
  final StreamController<SyncFault> _faults;
  final Completer<void> _done;

  // Incoming messages are handled one at a time, in order, behind this.
  Future<void> _inbox;

  PeerLinkState _state = PeerLinkState.idle;
  PeerId? _remotePeer;
  SyncFault? _lastFault;
  SyncIncompatibility? _incompatibility;
  ErrorMessage? _refusal;
  bool _helloReceived = false;
  StreamSubscription<List<int>>? _incoming;
  StreamSubscription<Change>? _localChanges;
  Timer? _pingTimer;
  bool _stateInFlight = false;
  String? _sentSnapshotId;
  int? _remoteMaxMessageSize;

  // The items larger than the other peer's maxMessageSize, already reported.
  final Set<String> _oversized = {};

  // Room for the JSON fields of a message around its base64 items.
  static const int _headerReserve = 1024;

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
    _channel.touch();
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
      auth: credentials,
      maxMessageSize: _channel.maxMessageSize,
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
      _reportFault(
        'read a frame from the peer',
        StateError('[PeerLink] the frame is not a peer message'),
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
    _reportFault(
      'The hello of the peer is larger than maxMessageSize ($max bytes): '
      'raise maxMessageSize',
      error,
      stackTrace,
    );
    unawaited(
      _refuse(
        code: PeerProtocol.errorHelloTooLarge,
        reason: 'The hello is larger than the maxMessageSize of '
            '${document.peerId}, $max bytes.',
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
          await _importState(state);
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
    _remoteMaxMessageSize = hello.maxMessageSize;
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

    final expected = expectedPeer;
    if (expected != null && hello.author != expected) {
      _reportFault(
        'check the peer of a link',
        StateError(
          '[PeerLink] the connection of $expected carries the peer '
          '${hello.author}',
        ),
      );
      return _refuse(
        code: PeerProtocol.errorPeerRefused,
        reason: 'This connection is for the peer $expected.',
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
      // Not a refusal: the next dial may get an answer.
      _reportFault('authenticate the peer', error, stackTrace);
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
    unawaited(_sendState(hello.versionVector));
  }

  /// Keeps why the peer refused this one, and tells a refused hello.
  void _recordRefusal(ErrorMessage error) {
    _refusal ??= error;
    if (SyncIncompatibility.isTerminalCode(error.code)) {
      _incompatibility ??=
          SyncIncompatibility(code: error.code, message: error.message);
    }
    if (error.code == PeerProtocol.errorHelloTooLarge) {
      _reportFault(
        'The hello of this peer is larger than the maxMessageSize of the '
        'other one: raise its maxMessageSize',
        error,
      );
    }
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

    final messages = _stateMessages(snapshot, changes);
    if (messages.isEmpty) {
      return;
    }
    _sentSnapshotId = messages.first.snapshot?.id ?? _sentSnapshotId;

    _stateInFlight = true;
    try {
      for (final message in messages) {
        await _send(message);
      }
    } finally {
      _stateInFlight = false;
    }
  }

  /// [snapshot] and [changes] in messages under the other peer's
  /// maxMessageSize, in order, up to the first item larger than it.
  List<PeerStateMessage> _stateMessages(
    Snapshot? snapshot,
    List<Change> changes,
  ) {
    PeerStateMessage message(Snapshot? snapshot, List<Change> changes) =>
        PeerStateMessage(
          documentId: document.documentId,
          snapshot: snapshot,
          changes: changes,
        );

    final budget = _budget;
    if (budget == null) {
      return [message(snapshot, changes)];
    }

    final messages = <PeerStateMessage>[];
    var batchSnapshot = snapshot;
    var batch = <Change>[];
    var bytes = 0;
    if (snapshot != null) {
      bytes = _base64Length(snapshot.toBytes().length);
      if (bytes > budget) {
        _reportOversized('snapshot ${snapshot.id}', bytes);
        return messages;
      }
    }
    for (final change in changes) {
      final size = _base64Length(change.toBytes().length) + 3;
      if (size > budget) {
        // The changes after it may depend on it.
        _reportOversized('change ${change.id}', size);
        break;
      }
      if (bytes + size > budget) {
        messages.add(message(batchSnapshot, batch));
        batchSnapshot = null;
        batch = [];
        bytes = 0;
      }
      batch.add(change);
      bytes += size;
    }
    if (batchSnapshot != null || batch.isNotEmpty) {
      messages.add(message(batchSnapshot, batch));
    }
    return messages;
  }

  /// The bytes of base64 items a message to the other peer may carry, `null`
  /// while it did not say.
  int? get _budget {
    final max = _remoteMaxMessageSize;
    if (max == null) {
      return null;
    }
    return max - _headerReserve - document.documentId.length;
  }

  static int _base64Length(int bytes) => (bytes + 2) ~/ 3 * 4;

  void _reportOversized(String item, int size) {
    if (!_oversized.add(item)) {
      return;
    }
    _reportFault(
      'The peer takes messages up to $_remoteMaxMessageSize bytes: raise its '
      'maxMessageSize',
      StateError('[PeerLink] $item needs $size bytes'),
    );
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

  Future<void> _importState(PeerStateMessage message) async {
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
      // The later changes of the peer would land on missing history.
      await _refuse(
        code: PeerProtocol.errorConcurrentSnapshot,
        reason: 'The snapshots of ${document.peerId} and $_remotePeer are '
            'concurrent.',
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
    final budget = _budget;
    if (budget != null) {
      final size = _base64Length(change.toBytes().length);
      if (size > budget) {
        return _reportOversized('change ${change.id}', size);
      }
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
    if (_channel.isExpired) {
      unawaited(_close());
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

  /// Queues [message]; a failed send closes the link.
  Future<void> _send(Message message) async {
    if (_state == PeerLinkState.closed) {
      return;
    }
    try {
      await _channel.send(
        _codec.encode(message)!,
        // Only ping and pong skip the line: the order of every other message
        // matters.
        urgent: message.type == MessageType.ping ||
            message.type == MessageType.pong,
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
    _channel.close();
    await _localChanges?.cancel();
    await _incoming?.cancel();
    await tryCatchIgnore(_connection.close);
    unawaited(_faults.close());
    _done.complete();
  }
}
