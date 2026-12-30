// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/common/common.dart';
import 'package:crdt_lf_sync/src/central/server/central_client_session.dart';
import 'package:crdt_lf_sync/src/central/server/central_server_strings.dart';
import 'package:crdt_lf_sync/src/central/server/registry.dart';
import 'package:crdt_lf_sync/src/central/server/server_event.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/serial_queue.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';
import 'package:crdt_lf_sync/src/common/server/event.dart';
import 'package:crdt_lf_sync/src/common/server/session_host.dart';
import 'package:meta/meta.dart';

/// {@template central_session_host}
/// CRDT-aware session host: the server half of the document sync protocol,
/// with no transport of its own.
///
/// `Central` is the name in code of the server-client mode: the server holds
/// the document and merges it.
///
/// It keeps the [CRDTServerRegistry], turns accepted connections into
/// [CentralClientSession]s and rebroadcasts applied changes. With
/// `alignedCompactAfter`, it also takes an aligned snapshot once every
/// subscribed client has confirmed the server's state.
///
/// Once running, it also sends each snapshot a document of the registry takes
/// to the clients of that document.
///
/// Feed it connections with [SessionHostServer.acceptConnection]. For a host
/// that owns its own `dart:io` socket, use `WebSocketServer` of
/// `crdt_socket_sync` instead.
/// {@endtemplate}
class CentralSessionHost extends SessionHostServer<CentralClientSession> {
  /// {@macro central_session_host}
  ///
  /// [alignedCompactAfter] turns aligned snapshots on. The host takes one when
  /// the clients of a document are aligned and its log holds more changes than
  /// this. The snapshot prunes the history, and the clients lose their undo.
  /// `null` takes none. Throws an [ArgumentError] when it is not positive.
  CentralSessionHost({
    required CRDTServerRegistry serverRegistry,
    super.compressor,
    super.messageCodec,
    super.maxBufferSize,
    super.maxFrameSize,
    super.maxMessageSize,
    super.plugins,
    int? alignedCompactAfter,
  })  : _serverRegistry = serverRegistry,
        _alignedCompactAfter = alignedCompactAfter,
        _aligning = <String, SerialQueue>{} {
    if (alignedCompactAfter != null && alignedCompactAfter <= 0) {
      throw ArgumentError.value(
        alignedCompactAfter,
        'alignedCompactAfter',
        'must be positive, or null to take no aligned snapshot',
      );
    }
  }

  final CRDTServerRegistry _serverRegistry;

  final int? _alignedCompactAfter;

  StreamSubscription<ServerSnapshot>? _registrySnapshots;

  // One queue for each document being aligned, dropped once idle.
  final Map<String, SerialQueue> _aligning;

  /// The registry holding the documents this host serves.
  CRDTServerRegistry get serverRegistry => _serverRegistry;

  @protected
  @override
  String get debugLabel => 'CentralSessionHost';

  @protected
  @override
  CentralClientSession createSession({
    required String id,
    required TransportConnection connection,
  }) {
    return CentralClientSession(
      id: id,
      connection: connection,
      serverRegistry: _serverRegistry,
      compressor: compressor,
      plugins: plugins,
      messageCodec: messageCodec,
      maxBufferSize: maxBufferSize,
      maxFrameSize: maxFrameSize,
      maxMessageSize: maxMessageSize,
    );
  }

  @protected
  @override
  void onRunning() {
    _registrySnapshots ??= _serverRegistry.snapshots.listen(
      _broadcastRegistrySnapshot,
      onError: (Object e, StackTrace stackTrace) => reportServerError(
        CentralServerStrings.registrySnapshotsFailed(e),
        e,
        stackTrace,
      ),
    );
  }

  @protected
  @override
  Future<void> onDispose() async {
    await _registrySnapshots?.cancel();

    // The registry closes what it holds open, and a durable one writes what
    // is still waiting first. Walking `documentIds` here instead would read
    // every document on disk back into memory just to dispose it, and would
    // leave the registry holding disposed documents.
    try {
      await _serverRegistry.close();
    } catch (e, stackTrace) {
      reportServerError(
        CentralServerStrings.registryCloseFailed(e),
        e,
        stackTrace,
      );
    }
  }

  @protected
  @override
  // `async` lets one switch return both void and Future handlers.
  // ignore: unnecessary_async
  FutureOr<void> handleSessionEvent(SessionEvent event) async {
    if (event is CentralSessionEvent) {
      switch (event.type) {
        case CentralSessionEventType.handshakeCompleted:
          return _handleSessionEventHandshakeCompleted(
            event as CentralSessionEventGeneric,
          );

        case CentralSessionEventType.changeApplied:
          return _handleSessionEventChangeApplied(
            event as CentralSessionEventChangeApplied,
          );

        case CentralSessionEventType.documentStatusCreated:
          return _handleSessionEventDocumentStatusRequest(
            event as CentralSessionEventGeneric,
          );

        case CentralSessionEventType.clientOutOfSync:
          return _handleSessionEventClientOutOfSync(
            event as CentralSessionEventGeneric,
          );
      }
    }

    return super.handleSessionEvent(event);
  }

  /// Add a server event for a handshake completed event
  Future<void> _handleSessionEventHandshakeCompleted(
    CentralSessionEventGeneric event,
  ) async {
    addServerEvent(
      ServerEvent(
        type: ServerEventType.clientHandshake,
        message: CentralServerStrings.sessionHandshake(
          event.sessionId,
          event.message,
        ),
        data: event.data,
      ),
    );
    await _compactAligned(event.sessionId);
  }

  Future<void> _compactAligned(String sessionId) async {
    final compactAfter = _alignedCompactAfter;
    if (compactAfter != null) {
      await _alignSession(sessionId, compactAfter: compactAfter);
    }
  }

  /// Run the snapshot coordinator for every document [sessionId] is subscribed
  /// to.
  ///
  /// A direct call ignores `alignedCompactAfter`.
  Future<void> maybeTakeAlignedSnapshotForSession(String sessionId) =>
      _alignSession(sessionId);

  Future<void> _alignSession(String sessionId, {int? compactAfter}) async {
    final session = sessionById(sessionId);
    if (session == null) {
      return;
    }
    for (final documentId in session.subscribedDocuments) {
      await _alignDocument(documentId, compactAfter: compactAfter);
    }
  }

  /// Take a snapshot (and prune the confirmed history) when every client
  /// subscribed to [documentId] has confirmed at least the server's current
  /// state.
  ///
  /// Alignment is derived from the version vectors clients report on their
  /// pings (and at handshake). The stability frontier is the intersection
  /// (per-peer minimum) of those vectors. Snapshotting only when the frontier
  /// covers the server's current version guarantees pruning never drops
  /// history a client has not yet confirmed — a lagging client still re-syncs
  /// from the stored snapshot on its next handshake.
  ///
  /// A direct call ignores `alignedCompactAfter`.
  Future<void> maybeTakeAlignedSnapshot(String documentId) =>
      _alignDocument(documentId);

  Future<void> _alignDocument(String documentId, {int? compactAfter}) {
    final queue = _aligning.putIfAbsent(
      documentId,
      () => SerialQueue(startsAtOnce: true),
    );
    final run = queue.run(
      () => _alignNow(documentId, compactAfter: compactAfter),
    );
    unawaited(
      // Not `run.then`: its future would fail too, with nobody to await it.
      tryCatchIgnore(() => run).then((_) {
        if (queue.isIdle && identical(_aligning[documentId], queue)) {
          _aligning.remove(documentId);
        }
      }),
    );
    return run;
  }

  Future<void> _alignNow(String documentId, {int? compactAfter}) async {
    if (!isRunning) {
      return;
    }

    final subscribed = sessions.values
        .where((session) => session.isSubscribedTo(documentId))
        .toList();
    if (subscribed.isEmpty) {
      return;
    }

    final versionVectors = <VersionVector>[];
    for (final session in subscribed) {
      final versionVector = session.lastKnownVersionVector;
      if (versionVector == null) {
        // A subscribed client has not reported its state yet: we cannot know
        // how far it has advanced, so pruning would be unsafe.
        return;
      }
      versionVectors.add(versionVector);
    }

    final frontier = VersionVector.intersection(versionVectors);

    final document = await _serverRegistry.getDocument(documentId);
    if (document == null) {
      return;
    }

    if (compactAfter != null &&
        document.exportChanges().length <= compactAfter) {
      return;
    }

    final serverVersion = document.getVersionVector();
    if (serverVersion.isEmpty) {
      return;
    }

    // Every client has confirmed at least the server's current state.
    if (!frontier.isStrictlyNewerOrEqualThan(serverVersion)) {
      return;
    }

    // Avoid redundant work: skip if a snapshot already covers this state.
    final existing = await _serverRegistry.getLatestSnapshot(documentId);
    if (existing != null &&
        existing.versionVector.isStrictlyNewerOrEqualThan(serverVersion)) {
      return;
    }

    await _serverRegistry.createSnapshot(documentId);

    addServerEvent(
      ServerEvent(
        type: ServerEventType.snapshotCreated,
        message: CentralServerStrings.aligned(documentId),
        data: {
          'documentId': documentId,
        },
      ),
    );
  }

  /// Sends the document status after [event] to the clients of its document.
  Future<void> _broadcastRegistrySnapshot(ServerSnapshot event) async {
    try {
      final document = await _serverRegistry.getDocument(event.documentId);
      if (document == null) {
        return;
      }
      await broadcastMessage(
        CentralMessage.documentStatus(
          documentId: event.documentId,
          snapshot: event.snapshot,
          changes: document.exportChanges(),
          versionVector: document.getVersionVector(),
        ),
      );
    } catch (e, stackTrace) {
      reportServerError(
        CentralServerStrings.snapshotBroadcastFailed(event.documentId, e),
        e,
        stackTrace,
      );
    }
  }

  /// 1. Add a server event for the change applied
  /// 1. Broadcast the change to the other clients
  Future<void> _handleSessionEventChangeApplied(
    CentralSessionEventChangeApplied event,
  ) {
    addServerEvent(
      ServerEvent(
        type: ServerEventType.clientChangeApplied,
        message: CentralServerStrings.sessionChangeApplied(
          event.sessionId,
          event.message,
        ),
      ),
    );
    return broadcastMessage(
      CentralMessage.change(
        documentId: event.documentId,
        change: event.change,
      ),
      excludeClientIds: [event.sessionId],
    );
  }

  /// Add a server event for a client out of sync event
  void _handleSessionEventClientOutOfSync(CentralSessionEventGeneric event) {
    addServerEvent(
      ServerEvent(
        type: CentralServerEventType.clientOutOfSync,
        message: CentralServerStrings.sessionOutOfSync(
          event.sessionId,
          event.message,
        ),
      ),
    );
  }

  /// Add a server event for a document status request event
  void _handleSessionEventDocumentStatusRequest(
    CentralSessionEventGeneric event,
  ) {
    addServerEvent(
      ServerEvent(
        type: CentralServerEventType.clientDocumentStatusCreated,
        message: CentralServerStrings.sessionStatusRequest(
          event.sessionId,
          event.message,
        ),
      ),
    );
  }

  @protected
  @override
  Future<void> handleSessionEventPingReceived(
    SessionEventGeneric event,
  ) async {
    await super.handleSessionEventPingReceived(event);
    // Clients piggy-back their version vector on pings; a ping may complete an
    // alignment and, past the threshold, let the server snapshot and prune.
    await _compactAligned(event.sessionId);
  }
}
