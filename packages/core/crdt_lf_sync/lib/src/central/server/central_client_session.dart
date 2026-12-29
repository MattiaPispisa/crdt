// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/common/common.dart';
import 'package:crdt_lf_sync/src/central/server/central_server_strings.dart';
import 'package:crdt_lf_sync/src/central/server/registry.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/common/server/client_session.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';
import 'package:crdt_lf_sync/src/common/server/server_strings.dart';

/// {@template central_client_session}
/// CRDT-aware client session on server.
///
/// Implements the document sync protocol on top of [ClientSession]:
/// handshake with version vectors, applying incoming changes to the
/// [CRDTServerRegistry] and answering document status requests. Handshakes,
/// changes and status requests are handled one at a time, in order of arrival.
///
/// When the registry fails on a change or on a status request, the session
/// reports the error and closes some time later, so that the client connects
/// again.
/// {@endtemplate}
class CentralClientSession extends ClientSession {
  /// {@macro central_client_session}
  ///
  /// Constructor
  CentralClientSession({
    required super.id,
    required super.connection,
    required CRDTServerRegistry serverRegistry,
    super.compressor,
    MessageCodec<Message>? messageCodec,
    super.maxBufferSize,
    super.maxFrameSize,
    super.maxMessageSize,
    super.plugins,
  })  : _serverRegistry = serverRegistry,
        _lastQueued = Future<void>.value(),
        _hasFailed = false,
        super.base(
          messageCodec: messageCodec ??
              JsonMessageCodec<Message>(
                toJson: (message) => message.toJson(),
                fromJson: (json) =>
                    CentralMessage.fromJson(json) ?? Message.fromJson(json),
              ),
        );

  /// The server registry
  final CRDTServerRegistry _serverRegistry;

  Future<void> _lastQueued;

  // Whether a change failed. Applied without it, a later one would hide that
  // it is missing: the next session gets them all.
  bool _hasFailed;

  /// Client peer ID
  PeerId? _clientAuthor;

  /// The client's most recently reported version vector.
  ///
  /// Seeded from the handshake and refreshed from every ping that carries one.
  /// The server uses it to know how far this client has advanced so it can
  /// take a snapshot once every client has confirmed the current state.
  VersionVector? _lastKnownVersionVector;

  /// The client's most recently reported version vector, if any.
  VersionVector? get lastKnownVersionVector => _lastKnownVersionVector;

  @override
  Future<void> handleTypedMessage(Message message) async {
    switch (message.type) {
      case CentralMessageType.handshakeRequest:
        return _queueRequest(
          () => _handleHandshakeRequest(message as HandshakeRequestMessage),
        );

      case CentralMessageType.change:
        final changeMessage = message as ChangeMessage;
        return _queueChanges(
          changes: [changeMessage.change],
          documentId: changeMessage.documentId,
        );

      case CentralMessageType.changes:
        final changesMessage = message as ChangesMessage;
        return _queueChanges(
          changes: changesMessage.changes,
          documentId: changesMessage.documentId,
        );

      case CentralMessageType.documentStatusRequest:
        return _queueRequest(
          () => closeWhenFailed(
            () => _handleDocumentStatusRequest(
              message as DocumentStatusRequestMessage,
            ),
            reason: CentralServerStrings.registryFailed,
          ),
        );

      case MessageType.ping:
        return _handlePingMessage(message as PingMessage);
    }
  }

  Future<void> _queue(Future<void> Function() work) {
    final done = _lastQueued.then((_) => work());
    _lastQueued = tryCatchIgnore(() => done);
    return done;
  }

  Future<void> _queueRequest(Future<void> Function() work) =>
      _queue(() async => isClosed ? null : await work());

  Future<void> _queueChanges({
    required List<Change> changes,
    required String documentId,
  }) =>
      outliveSession(
        () => _queue(
          () => _handleChangesMessage(
            changes: changes,
            documentId: documentId,
          ),
        ),
      );

  // Not awaited: a send to a slow client must not hold back the queue.
  void _reply(Message message, {SessionEvent? sentEvent}) => unawaited(
        tryCatchIgnore(() async {
          await sendMessage(message);
          if (sentEvent != null) {
            addSessionEvent(sentEvent);
          }
        }),
      );

  void _replyNotFound(String documentId) => _reply(
        Message.error(
          documentId: documentId,
          code: Protocol.errorDocumentNotFound,
          message: CentralServerStrings.documentNotFound(documentId),
        ),
      );

  Future<CRDTDocument?> _findDocument(String documentId) async =>
      await _serverRegistry.hasDocument(documentId)
          ? await _serverRegistry.getDocument(documentId)
          : null;

  /// What [document] holds and the client cannot read.
  ///
  /// Read from [CRDTDocument.describeDataRequirements], so a server that only
  /// stores and forwards a document still answers.
  ///
  /// Empty when the client declares nothing: silence is never a refusal, since
  /// the client could never recover from one.
  List<CapabilityMismatch> _missingClientCapabilities({
    required CRDTDocument document,
    required SyncCapabilities? clientCapabilities,
  }) {
    if (clientCapabilities == null || clientCapabilities.isEmpty) {
      return const [];
    }

    return clientCapabilities.missingFrom(document.describeDataRequirements());
  }

  /// Handle handshake
  Future<void> _handleHandshakeRequest(HandshakeRequestMessage message) async {
    final documentId = message.documentId;

    final mismatched = await refuseProtocolMismatch(
      documentId: documentId,
      clientVersion: message.protocolVersion,
    );
    if (mismatched) {
      return;
    }

    final document = await _findDocument(documentId);
    if (isClosed) {
      return;
    }
    if (document == null) {
      return _replyNotFound(documentId);
    }

    final missing = _missingClientCapabilities(
      document: document,
      clientCapabilities: message.capabilities,
    );

    if (missing.isNotEmpty) {
      return refuse(
        documentId: documentId,
        code: Protocol.errorUnsupportedClient,
        reason: CentralServerStrings.unsupportedClient(missing),
      );
    }

    _clientAuthor = message.author;
    _lastKnownVersionVector = message.versionVector;
    registerDocument(documentId);

    final snapshot = await _serverRegistry.getLatestSnapshot(documentId);
    if (isClosed) {
      return;
    }

    _reply(
      HandshakeResponseMessage(
        documentId: documentId,
        changes: document.exportChangesNewerThan(message.versionVector),
        snapshot: snapshot,
        sessionId: id,
        versionVector: document.getVersionVector(),
        acceptsFragments: true,
      ),
      sentEvent: CentralSessionEventGeneric(
        sessionId: id,
        type: CentralSessionEventType.handshakeCompleted,
        message: CentralServerStrings.handshakeCompleted(documentId),
        data: {
          'documentId': documentId,
          'peerId': _clientAuthor.toString(),
        },
      ),
    );
  }

  Future<void> _handleChangesMessage({
    required List<Change> changes,
    required String documentId,
  }) async {
    if (_hasFailed) {
      return;
    }
    final bool hasDocument;
    try {
      hasDocument = await _serverRegistry.hasDocument(documentId);
    } catch (e, stackTrace) {
      reportHandleFailure(e, stackTrace);
      return _onRegistryFailure();
    }

    if (!hasDocument) {
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: CentralServerStrings.noDocumentForChanges(
            documentId,
            changes.map((c) => c.id),
          ),
        ),
      );
      return;
    }

    if (!isSubscribedTo(documentId)) {
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: CentralServerStrings.notSubscribed(
            documentId,
            changes.map((c) => c.id),
          ),
        ),
      );
      return;
    }

    for (final change in changes) {
      try {
        final applied = await _serverRegistry.applyChange(documentId, change);

        if (applied) {
          addSessionEvent(
            CentralSessionEventChangeApplied(
              sessionId: id,
              message: CentralServerStrings.changeApplied(documentId),
              documentId: documentId,
              change: change,
            ),
          );
        }
      } on CausallyNotReadyException {
        _askResync(documentId);
      } on MissingDependencyException {
        _askResync(documentId);
      } catch (e, stackTrace) {
        addSessionEvent(
          SessionEventGeneric(
            sessionId: id,
            type: SessionEventType.error,
            message: CentralServerStrings.applyFailed(change.id, e),
            error: e,
            stackTrace: stackTrace,
          ),
        );
        return _onRegistryFailure();
      }
    }
  }

  void _onRegistryFailure() {
    _hasFailed = true;
    closeAfterFailure(reason: CentralServerStrings.registryFailed);
  }

  /// Tells the client that it is out of sync
  void _askResync(String documentId) {
    if (!isClosed) {
      _reply(
        Message.error(
          documentId: documentId,
          code: CentralProtocol.errorOutOfSync,
          message: CentralServerStrings.outOfSync,
        ),
      );
    }
    addSessionEvent(
      CentralSessionEventGeneric(
        sessionId: id,
        type: CentralSessionEventType.clientOutOfSync,
        message: CentralServerStrings.outOfSync,
      ),
    );
  }

  /// Handle snapshot request
  Future<void> _handleDocumentStatusRequest(
    DocumentStatusRequestMessage message,
  ) async {
    final documentId = message.documentId;
    final document = await _findDocument(documentId);
    if (isClosed) {
      return;
    }

    if (document == null) {
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: CentralServerStrings.noDocumentForSnapshot(documentId),
        ),
      );
      return _replyNotFound(documentId);
    }

    registerDocument(documentId, notifyPlugins: false);

    final snapshot = await _serverRegistry.getLatestSnapshot(documentId);
    if (isClosed) {
      return;
    }
    final versionVector = message.versionVector;

    _reply(
      CentralMessage.documentStatus(
        documentId: documentId,
        snapshot: snapshot,
        changes: versionVector == null
            ? document.exportChanges()
            : document.exportChangesNewerThan(versionVector),
        versionVector: document.getVersionVector(),
      ),
      sentEvent: CentralSessionEventGeneric(
        sessionId: id,
        type: CentralSessionEventType.documentStatusCreated,
        message: CentralServerStrings.snapshotRequested(documentId),
        data: {
          'documentId': documentId,
          'peerId': _clientAuthor.toString(),
        },
      ),
    );
  }

  Future<void> _handlePingMessage(PingMessage message) async {
    if (message.versionVector != null) {
      _lastKnownVersionVector = message.versionVector;
    }

    final pongMessage = Message.pong(
      documentId: message.documentId,
      originalTimestamp: message.timestamp,
      responseTimestamp: clock.now().millisecondsSinceEpoch,
    );
    await sendMessage(pongMessage);

    addSessionEvent(
      SessionEventGeneric(
        sessionId: id,
        type: SessionEventType.pingReceived,
        message: SessionStrings.pingReceived,
      ),
    );
  }
}
