// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/common/common.dart';
import 'package:crdt_lf_sync/src/central/server/central_server_strings.dart';
import 'package:crdt_lf_sync/src/central/server/registry.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/server/client_session.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';
import 'package:crdt_lf_sync/src/common/server/server_strings.dart';

/// {@template central_client_session}
/// CRDT-aware client session on server.
///
/// Implements the document sync protocol on top of [ClientSession]:
/// handshake with version vectors, applying incoming changes to the
/// [CRDTServerRegistry] and answering document status requests.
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
        return _handleHandshakeRequest(
          message as HandshakeRequestMessage,
        );

      case CentralMessageType.change:
        final changeMessage = message as ChangeMessage;
        return _handleChangesMessage(
          changes: [changeMessage.change],
          documentId: changeMessage.documentId,
        );

      case CentralMessageType.changes:
        final changesMessage = message as ChangesMessage;
        return _handleChangesMessage(
          changes: changesMessage.changes,
          documentId: changesMessage.documentId,
        );

      case CentralMessageType.documentStatusRequest:
        return _handleDocumentStatusRequest(
          message as DocumentStatusRequestMessage,
        );

      case MessageType.ping:
        return _handlePingMessage(message as PingMessage);
    }
  }

  /// What this document's data holds and the client cannot read.
  ///
  /// Read from [CRDTDocument.describeDataRequirements], so a server that only
  /// stores and forwards a document still answers.
  ///
  /// Empty when the client declares nothing: silence is never a refusal, since
  /// the client could never recover from one.
  Future<List<CapabilityMismatch>> _missingClientCapabilities({
    required String documentId,
    required SyncCapabilities? clientCapabilities,
  }) async {
    if (clientCapabilities == null || clientCapabilities.isEmpty) {
      return const [];
    }

    final document = await _serverRegistry.getDocument(documentId);
    if (document == null) {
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

    final hasDocument = await _serverRegistry.hasDocument(documentId);

    if (!hasDocument) {
      // send error message if the document does not exist
      return sendMessage(
        Message.error(
          documentId: documentId,
          code: Protocol.errorDocumentNotFound,
          message: CentralServerStrings.documentNotFound(documentId),
        ),
      );
    }

    final missing = await _missingClientCapabilities(
      documentId: documentId,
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

    final document = (await _serverRegistry.getDocument(documentId))!;
    final snapshot = await _serverRegistry.getLatestSnapshot(documentId);

    // Use exportChangesNewerThan to get changes newer than client's version
    late List<Change> changes;
    changes = document.exportChangesNewerThan(message.versionVector);

    // Get the server's version vector representing the state
    // after snapshot and changes
    final serverVersionVector = document.getVersionVector();

    final response = HandshakeResponseMessage(
      documentId: documentId,
      changes: changes,
      snapshot: snapshot,
      sessionId: id,
      versionVector: serverVersionVector,
      acceptsFragments: true,
    );

    await sendMessage(response);

    addSessionEvent(
      CentralSessionEventGeneric(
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
    final hasDocument = await _serverRegistry.hasDocument(documentId);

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
        await _askResync(documentId);
      } on MissingDependencyException {
        await _askResync(documentId);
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
      }
    }
  }

  /// Tells the client that it is out of sync
  Future<void> _askResync(String documentId) async {
    await sendMessage(
      Message.error(
        documentId: documentId,
        code: CentralProtocol.errorOutOfSync,
        message: CentralServerStrings.outOfSync,
      ),
    );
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
    final hasDocument = await _serverRegistry.hasDocument(documentId);

    if (!hasDocument) {
      // send error message if the document does not exist
      addSessionEvent(
        SessionEventGeneric(
          sessionId: id,
          type: SessionEventType.error,
          message: CentralServerStrings.noDocumentForSnapshot(documentId),
        ),
      );
      return sendMessage(
        Message.error(
          documentId: documentId,
          code: Protocol.errorDocumentNotFound,
          message: CentralServerStrings.documentNotFound(documentId),
        ),
      );
    }

    if (!isSubscribedTo(documentId)) {
      registerDocument(documentId, notifyPlugins: false);
    }

    final snapshot = await _serverRegistry.getLatestSnapshot(documentId);

    // Use exportChangesNewerThan to get changes newer than client's version
    final document = (await _serverRegistry.getDocument(documentId))!;
    late List<Change> changes;
    if (message.versionVector != null) {
      changes = document.exportChangesNewerThan(message.versionVector!);
    } else {
      changes = document.exportChanges();
    }

    // Get the server's version vector representing
    // the state after snapshot and changes
    final serverVersionVector = document.getVersionVector();

    final response = CentralMessage.documentStatus(
      documentId: documentId,
      snapshot: snapshot,
      changes: changes,
      versionVector: serverVersionVector,
    );
    await sendMessage(response);

    addSessionEvent(
      CentralSessionEventGeneric(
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
