// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/client/central_sync_manager.dart';
import 'package:crdt_lf_sync/src/central/common/common.dart';
import 'package:crdt_lf_sync/src/common/client/server_link.dart';
import 'package:crdt_lf_sync/src/common/client/session_client.dart';
import 'package:crdt_lf_sync/src/common/client/stated_capabilities.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/common/plugin/client.dart';
import 'package:crdt_lf_sync/src/common/plugin/protocol_codec.dart';

/// The client of the server–client mode, on any transport.
///
/// Retries a failed connection up to [CentralProtocol.maxReconnectAttempts]
/// times, [CentralProtocol.reconnectInterval] apart.
///
/// {@template transport_client}
/// Every [connect], and every reconnect, opens a new [TransportConnection]
/// through the [TransportConnector]. See
/// [Custom transport](https://mattiapispisa.it/crdt/docs/connectors/sync/custom-transport).
///
/// A first [connect] that fails retries the same way as a lost connection.
/// [disconnect] and [dispose] stop the retries.
///
/// A message larger than `maxFrameSize` goes as fragments to a remote side
/// that joins them. See
/// [Large messages](https://mattiapispisa.it/crdt/docs/connectors/sync/connection#large-messages).
/// {@endtemplate}
class TransportCentralClient extends CRDTSessionClient {
  /// Syncs [document] as [author] over the connections [connector] opens.
  ///
  /// [capabilities] states what this build can read. One passed here is sent
  /// as **complete**, so the server also refuses a kind left out. Leave it out
  /// and it is derived from the document with
  /// [CRDTDocument.describeBuildCapabilities], sent as incomplete.
  ///
  /// {@macro sync_limits}
  TransportCentralClient({
    required TransportConnector connector,
    required CRDTDocument document,
    required PeerId author,
    Compressor? compressor,
    MessageCodec<Message>? messageCodec,
    Duration? pingInterval,
    Duration? pingTimeout,
    int? maxBufferSize,
    int? maxFrameSize,
    int? maxMessageSize,
    List<ClientSyncPlugin>? plugins,
    DocumentCapabilities? capabilities,
  }) : this.test(
          document: document,
          author: author,
          transportFactory: () => Transport.create(connector),
          compressor: compressor,
          messageCodec: messageCodec,
          pingInterval: pingInterval,
          pingTimeout: pingTimeout,
          maxBufferSize: maxBufferSize,
          maxFrameSize: maxFrameSize,
          maxMessageSize: maxMessageSize,
          plugins: plugins,
          capabilities: capabilities,
        );

  /// Syncs [document] over the [Transport]s that [transportFactory] builds,
  /// one per connect.
  TransportCentralClient.test({
    required this.document,
    required this.author,
    required Transport Function() transportFactory,
    Compressor? compressor,
    MessageCodec<Message>? messageCodec,
    Duration? pingInterval,
    Duration? pingTimeout,
    int? maxBufferSize,
    int? maxFrameSize,
    int? maxMessageSize,
    super.plugins,
    DocumentCapabilities? capabilities,
  }) : _declaredCapabilities = capabilities {
    _syncManager = CentralSyncManager(document: document, client: this);
    _link = ServerLink(
      name: 'TransportCentralClient',
      client: this,
      handshake: handshake,
      send: sendMessage,
      connect: connect,
      disconnect: disconnect,
      updateStatus: updateConnectionStatus,
      handleError: handleErrorMessage,
      transportFactory: transportFactory,
      codec: messageCodec ?? jsonProtocolCodec(CentralMessage.fromJson),
      compressor: compressor,
      openingType: CentralMessageType.handshakeRequest,
      opening: _opening,
      ping: _ping,
      onMessage: _handleMessage,
      // A resync can close a gap, and the connection stays up.
      ownErrors: {CentralProtocol.errorOutOfSync: _syncManager.onOutOfSync},
      reconnectDelay: (_) => CentralProtocol.reconnectInterval,
      maxReconnectAttempts: CentralProtocol.maxReconnectAttempts,
      pingInterval: pingInterval,
      pingTimeout: pingTimeout,
      maxBufferSize: maxBufferSize,
      maxFrameSize: maxFrameSize,
      maxMessageSize: maxMessageSize,
    );

    messages.listen(_link.receive);
  }

  @override
  final CRDTDocument document;

  /// Author of the document
  @override
  final PeerId author;

  final DocumentCapabilities? _declaredCapabilities;

  /// What this build tells the server it can read.
  ///
  /// Defaults to [CRDTDocument.describeBuildCapabilities], sent as
  /// **incomplete**: an app usually opens a handler after connecting, so a kind
  /// it does not name is passed over rather than refused. One passed at
  /// construction is sent as complete, and a kind left out refuses the client.
  ///
  /// Either way, a kind that **is** named is checked in full: a missing
  /// operation kind, or a snapshot blob of another layout, refuses the client.
  ///
  /// One passed at construction also names
  /// [CRDTDocument.builtInCapabilities], which every build reads.
  DocumentCapabilities get capabilities =>
      readableCapabilities(document, _declaredCapabilities);

  /// [capabilities] as the peer states them, or `null` when they claim nothing.
  ///
  /// Complete when they were passed at construction, incomplete when they come
  /// from the document; see [capabilities].
  SyncCapabilities? get statedCapabilities => toStatedCapabilities(
        capabilities,
        complete: _declaredCapabilities != null,
      );

  @override
  String? get sessionId => _link.lifecycle.sessionId;

  /// Sync manager
  late final CentralSyncManager _syncManager;

  late final ServerLink _link;

  @override
  Stream<Message> get messages => _link.lifecycle.messages;

  /// Connect to the server
  ///
  /// Returns true if the connection is successful, false otherwise
  ///
  /// 1. Setup the [Transport] for the connection
  /// 1. Start listening for incoming data
  /// 1. Start the ping timer
  /// 1. Perform the handshake
  ///
  /// If the handshake is successful then incoming messages are handled
  /// by [messages] stream
  ///
  /// If the handshake fails then the client will attempt to reconnect
  @override
  Future<bool> connect() => _link.lifecycle.connect();

  @override
  Future<void> disconnect() => _link.lifecycle.disconnect();

  /// Send a message to the server
  ///
  /// If [attemptReconnect] is true, then the client will attempt to reconnect
  /// on connection error
  @override
  Future<void> sendMessage(
    Message message, {
    bool attemptReconnect = true,
  }) =>
      _link.lifecycle.send(message, attemptReconnect: attemptReconnect);

  @override
  Future<void> sendChange(Change change) async {
    await _syncManager.sendChange(change);
  }

  @override
  Future<void> requestSync() async {
    await tryCatchIgnore(() async {
      await _syncManager.requestDocumentStatus();
    });
  }

  Message _ping() => Message.ping(
        documentId: document.documentId,
        timestamp: clock.now().millisecondsSinceEpoch,
        // Report our version vector so the server can coordinate snapshots
        // once every client has confirmed a common frontier.
        versionVector: document.getVersionVector(),
      );

  Message _opening() {
    _syncManager.onOpening();
    return HandshakeRequestMessage(
      versionVector: document.getVersionVector(),
      documentId: document.documentId,
      author: author,
      capabilities: statedCapabilities,
      acceptsFragments: true,
    );
  }

  FutureOr<void> _handleMessage(Message message) {
    switch (message.type) {
      case CentralMessageType.handshakeResponse:
        return _handleHandshakeResponse(message as HandshakeResponseMessage);

      case CentralMessageType.change:
        _syncManager.applyChange((message as ChangeMessage).change);

      case CentralMessageType.documentStatus:
        final status = message as DocumentStatusMessage;
        return _importServedState(
          changes: status.changes,
          snapshot: status.snapshot,
          serverVersionVector: status.versionVector,
        );
    }
  }

  /// Handles the handshake response
  ///
  /// Completes the handshake and merges the changes
  /// and snapshot into the document
  Future<void> _handleHandshakeResponse(
    HandshakeResponseMessage message,
  ) async {
    if (refuseServerProtocolMismatch(message.protocolVersion)) {
      return;
    }

    _link.lifecycle.sessionId = message.sessionId;

    // Complete the handshake first so that merge can send messages
    handshake.succeed();

    // The handshake is already done, so nothing else would report a failed
    // import: the client would look connected while holding none of the
    // server's state. Reconnecting re-serves the same state, so the status
    // stays `error` instead of starting a loop. Read `lastFault` for the
    // reason.
    _syncManager.onHandshake();
    await _importServedState(
      changes: message.changes,
      snapshot: message.snapshot,
      serverVersionVector: message.versionVector,
    );
  }

  Future<void> _importServedState({
    required List<Change>? changes,
    required Snapshot? snapshot,
    required VersionVector serverVersionVector,
  }) =>
      _link.lifecycle.importServedState(
        () => _syncManager.import(
          changes: changes,
          snapshot: snapshot,
          serverVersionVector: serverVersionVector,
        ),
        holdsError: () => _syncManager.isStopped,
      );

  @override
  void dispose() {
    _link.dispose(closeStreams: closeClientStreams);
    _syncManager.dispose();
  }
}
