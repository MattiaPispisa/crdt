// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/client/central_sync_manager.dart';
import 'package:crdt_lf_sync/src/central/common/common.dart';
import 'package:crdt_lf_sync/src/common/client/client_strings.dart';
import 'package:crdt_lf_sync/src/common/client/connection_lifecycle.dart';
import 'package:crdt_lf_sync/src/common/client/plugin_guard.dart';
import 'package:crdt_lf_sync/src/common/client/session_client.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/common/plugin/client.dart';
import 'package:crdt_lf_sync/src/common/plugin/common.dart';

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
  }) : this._(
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
    required CRDTDocument document,
    required PeerId author,
    required Transport Function() transportFactory,
    Compressor? compressor,
    MessageCodec<Message>? messageCodec,
    Duration? pingInterval,
    Duration? pingTimeout,
    int? maxBufferSize,
    int? maxFrameSize,
    int? maxMessageSize,
    List<ClientSyncPlugin>? plugins,
    DocumentCapabilities? capabilities,
  }) : this._(
          document: document,
          author: author,
          transportFactory: transportFactory,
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

  TransportCentralClient._({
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
    _lifecycle = ConnectionLifecycle(
      name: 'TransportCentralClient',
      handshake: handshake,
      status: () => connectionStatusValue,
      updateStatus: updateConnectionStatus,
      isUnsupported: () => isUnsupported,
      transportFactory: transportFactory,
      codec: CompressedCodec<Message>(
        PluginAwareMessageCodec.fromPlugins(
          plugins: plugins,
          defaultCodec: messageCodec ??
              JsonMessageCodec<Message>(
                toJson: (message) => message.toJson(),
                fromJson: (json) =>
                    CentralMessage.fromJson(json) ?? Message.fromJson(json),
              ),
        ),
        compressor: compressor ?? NoCompression.instance,
      ),
      openingType: CentralMessageType.handshakeRequest,
      open: _performHandshake,
      reconnect: connect,
      ping: _sendPing,
      onConnected: () => _notifyPlugins((plugin) => plugin.onConnected()),
      onDisconnected: () => _notifyPlugins((plugin) => plugin.onDisconnected()),
      reconnectDelay: (_) => CentralProtocol.reconnectInterval,
      maxReconnectAttempts: CentralProtocol.maxReconnectAttempts,
      pingInterval: pingInterval ?? Protocol.pingInterval,
      pingTimeout: pingTimeout ?? Protocol.pingTimeout,
      maxBufferSize: maxBufferSize ?? Protocol.maxBufferSize,
      maxFrameSize: maxFrameSize ?? Protocol.maxFrameSize,
      maxMessageSize: maxMessageSize ?? Protocol.maxMessageSize,
      reportFault: reportSyncFault,
    );

    messages.listen(_onMessage);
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
  DocumentCapabilities get capabilities {
    final declared = _declaredCapabilities;
    if (declared == null) {
      return document.describeBuildCapabilities();
    }
    return DocumentCapabilities({
      ...CRDTDocument.builtInCapabilities.byHandlerType,
      ...declared.byHandlerType,
    });
  }

  /// [capabilities] as the peer states them, or `null` when they claim nothing.
  ///
  /// Complete when they were passed at construction, incomplete when they come
  /// from the document; see [capabilities].
  SyncCapabilities? get statedCapabilities {
    final stated = capabilities;
    if (stated.isEmpty) {
      return null;
    }
    return SyncCapabilities(stated, complete: _declaredCapabilities != null);
  }

  @override
  String? get sessionId => _lifecycle.sessionId;

  /// Sync manager
  late final CentralSyncManager _syncManager;

  late final ConnectionLifecycle _lifecycle;

  @override
  Stream<Message> get messages => _lifecycle.messages;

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
  Future<bool> connect() => _lifecycle.connect();

  @override
  Future<void> disconnect() => _lifecycle.disconnect();

  /// Send a message to the server
  ///
  /// If [attemptReconnect] is true, then the client will attempt to reconnect
  /// on connection error
  @override
  Future<void> sendMessage(
    Message message, {
    bool attemptReconnect = true,
  }) =>
      _lifecycle.send(message, attemptReconnect: attemptReconnect);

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

  Future<void> _sendPing() async {
    final pingMessage = Message.ping(
      documentId: document.documentId,
      timestamp: clock.now().millisecondsSinceEpoch,
      // Report our version vector so the server can coordinate snapshots
      // once every client has confirmed a common frontier.
      versionVector: document.getVersionVector(),
    );
    await sendMessage(pingMessage);
  }

  /// Performs the handshake with the server
  ///
  /// Returns true if the handshake is successful, false otherwise
  ///
  /// [Protocol.handshakeTimeout] is the maximum time to wait
  /// for the handshake response
  ///
  /// Handshake is not attempted to reconnect
  Future<bool> _performHandshake() {
    _syncManager.onOpening();
    final handshakeRequest = HandshakeRequestMessage(
      versionVector: document.getVersionVector(),
      documentId: document.documentId,
      author: author,
      capabilities: statedCapabilities,
      acceptsFragments: true,
    );

    return handshake.perform(
      // do not attempt to reconnect on handshake error
      // because the reconnect will handle it.
      send: () => sendMessage(handshakeRequest, attemptReconnect: false),
      timeout: Protocol.handshakeTimeout,
    );
  }

  void _notifyPlugins(void Function(ClientSyncPlugin plugin) notify) {
    for (final plugin in plugins) {
      guardPlugin(plugin, notify, reportFault: reportSyncFault);
    }
  }

  Future<void> _onMessage(Message message) async {
    // Queued before a disconnect.
    if (!_lifecycle.wantsConnection) {
      return;
    }
    try {
      await _handleMessage(message);
    } catch (error, stackTrace) {
      if (!_lifecycle.wantsConnection) {
        return;
      }
      reportSyncFault(
        SyncFault(
          reason: ClientStrings.handleMessage(message.type),
          error: error,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  /// Handles incoming messages
  Future<void> _handleMessage(Message message) async {
    // An error arrives on this connection, so it is about this client's one
    // document whatever the field says. The server may not be able to name it
    // — it answers a frame it could not read — and dropping the answer would
    // leave the client waiting for it.
    if (message is! ErrorMessage && message.documentId != document.documentId) {
      return;
    }

    _notifyPlugins((plugin) => plugin.onMessage(message));

    switch (message.type) {
      case CentralMessageType.handshakeResponse:
        await _handleHandshakeResponse(message as HandshakeResponseMessage);

      case CentralMessageType.change:
        _handleChangeMessage(message as ChangeMessage);

      case CentralMessageType.documentStatus:
        await _handleDocumentStatusMessage(message as DocumentStatusMessage);

      case MessageType.ping:
        await _handlePingMessage(message as PingMessage);

      case MessageType.error:
        _handleErrorMessage(message as ErrorMessage);

      case MessageType.pong:
      case CentralMessageType.handshakeRequest:
      case CentralMessageType.documentStatusRequest:
        break;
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

    _lifecycle.sessionId = message.sessionId;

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
      _lifecycle.importServedState(
        () => _syncManager.import(
          changes: changes,
          snapshot: snapshot,
          serverVersionVector: serverVersionVector,
        ),
        holdsError: () => _syncManager.isStopped,
      );

  void _handleChangeMessage(ChangeMessage message) {
    _syncManager.applyChange(message.change);
  }

  Future<void> _handleDocumentStatusMessage(
    DocumentStatusMessage message,
  ) async {
    await _importServedState(
      changes: message.changes,
      snapshot: message.snapshot,
      serverVersionVector: message.versionVector,
    );
  }

  Future<void> _handlePingMessage(PingMessage message) async {
    final pongMessage = PongMessage(
      documentId: document.documentId,
      originalTimestamp: message.timestamp,
      responseTimestamp: clock.now().millisecondsSinceEpoch,
    );
    // A failed send reports its own fault.
    await tryCatchIgnore(() => sendMessage(pongMessage));
  }

  void _handleErrorMessage(ErrorMessage message) {
    // The one code this mode answers by itself: a resync can close a gap, and
    // the connection stays up.
    if (message.code == CentralProtocol.errorOutOfSync) {
      _syncManager.onOutOfSync();
      return;
    }

    if (handshake.inProgress) {
      _lifecycle.markLossExplained();
    }
    handleErrorMessage(message);
  }

  @override
  void dispose() {
    // The plugins hear of the disconnect at its end: a fault of theirs still
    // needs the stream.
    unawaited(disconnect().whenComplete(closeClientStreams));

    _notifyPlugins((plugin) => plugin.dispose());

    _lifecycle.dispose();
    _syncManager.dispose();
  }
}
