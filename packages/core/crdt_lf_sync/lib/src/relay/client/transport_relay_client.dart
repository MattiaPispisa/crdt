// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:math';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/connection_lifecycle.dart';
import 'package:crdt_lf_sync/src/common/client/status.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/plugin/client.dart';
import 'package:crdt_lf_sync/src/common/plugin/common.dart';
import 'package:crdt_lf_sync/src/relay/client/relay_client.dart';
import 'package:crdt_lf_sync/src/relay/client/relay_sync_manager.dart';
import 'package:crdt_lf_sync/src/relay/common/common.dart';

/// The client of the relay mode, on any transport.
///
/// Every [connect], and every reconnect, opens a new [TransportConnection]
/// through the [TransportConnector]. See
/// [Custom transport](https://mattiapispisa.it/crdt/docs/connectors/sync/custom-transport).
///
/// Reconnects with exponential backoff plus jitter
/// ([RelayProtocol.reconnectBaseDelay], doubled per attempt up to
/// [RelayProtocol.reconnectMaxDelay]) and, unlike `TransportClient`,
/// retries forever by default ([maxReconnectAttempts] can bound it). A first
/// [connect] that fails retries the same way, so a client started offline
/// joins once the relay is reachable. [disconnect] and [dispose] stop the
/// retries.
///
/// A message larger than `maxFrameSize` goes as fragments to a relay that
/// joins them. See
/// [Large messages](https://mattiapispisa.it/crdt/docs/connectors/sync/connection#large-messages).
class TransportRelayClient extends RelaySocketClient {
  /// Syncs [document] as [author] over the connections [connector] opens.
  ///
  /// {@macro sync_limits}
  TransportRelayClient({
    required TransportConnector connector,
    required CRDTDocument document,
    required PeerId author,
    Compressor? compressor,
    MessageCodec<Message>? messageCodec,
    Duration? pingInterval,
    Duration? pingTimeout,
    Duration? handshakeTimeout,
    int? maxBufferSize,
    int? maxFrameSize,
    int? maxMessageSize,
    int? maxReconnectAttempts,
    Duration? reconnectBaseDelay,
    Duration? reconnectMaxDelay,
    Duration? reconnectJitter,
    List<ClientSyncPlugin>? plugins,
  }) : this._(
          document: document,
          author: author,
          transportFactory: () => Transport.create(connector),
          compressor: compressor,
          messageCodec: messageCodec,
          pingInterval: pingInterval,
          pingTimeout: pingTimeout,
          handshakeTimeout: handshakeTimeout,
          maxBufferSize: maxBufferSize,
          maxFrameSize: maxFrameSize,
          maxMessageSize: maxMessageSize,
          maxReconnectAttempts: maxReconnectAttempts,
          reconnectBaseDelay: reconnectBaseDelay,
          reconnectMaxDelay: reconnectMaxDelay,
          reconnectJitter: reconnectJitter,
          plugins: plugins,
        );

  /// Syncs [document] over the [Transport]s that [transportFactory] builds,
  /// one per connect. [random] drives the reconnect jitter.
  TransportRelayClient.test({
    required CRDTDocument document,
    required PeerId author,
    required Transport Function() transportFactory,
    Compressor? compressor,
    MessageCodec<Message>? messageCodec,
    Duration? pingInterval,
    Duration? pingTimeout,
    Duration? handshakeTimeout,
    int? maxBufferSize,
    int? maxFrameSize,
    int? maxMessageSize,
    int? maxReconnectAttempts,
    Duration? reconnectBaseDelay,
    Duration? reconnectMaxDelay,
    Duration? reconnectJitter,
    Random? random,
    List<ClientSyncPlugin>? plugins,
  }) : this._(
          document: document,
          author: author,
          transportFactory: transportFactory,
          compressor: compressor,
          messageCodec: messageCodec,
          pingInterval: pingInterval,
          pingTimeout: pingTimeout,
          handshakeTimeout: handshakeTimeout,
          maxBufferSize: maxBufferSize,
          maxFrameSize: maxFrameSize,
          maxMessageSize: maxMessageSize,
          maxReconnectAttempts: maxReconnectAttempts,
          reconnectBaseDelay: reconnectBaseDelay,
          reconnectMaxDelay: reconnectMaxDelay,
          reconnectJitter: reconnectJitter,
          random: random,
          plugins: plugins,
        );

  TransportRelayClient._({
    required this.document,
    required this.author,
    required Transport Function() transportFactory,
    Compressor? compressor,
    MessageCodec<Message>? messageCodec,
    Duration? pingInterval,
    Duration? pingTimeout,
    Duration? handshakeTimeout,
    int? maxBufferSize,
    int? maxFrameSize,
    int? maxMessageSize,
    this.maxReconnectAttempts,
    Duration? reconnectBaseDelay,
    Duration? reconnectMaxDelay,
    Duration? reconnectJitter,
    Random? random,
    super.plugins,
  })  : _handshakeTimeout = handshakeTimeout ?? Protocol.handshakeTimeout,
        _reconnectBaseDelay =
            reconnectBaseDelay ?? RelayProtocol.reconnectBaseDelay,
        _reconnectMaxDelay =
            reconnectMaxDelay ?? RelayProtocol.reconnectMaxDelay,
        _reconnectJitter = reconnectJitter ?? RelayProtocol.reconnectJitter,
        _random = random ?? Random() {
    _syncManager = RelaySyncManager(document: document, client: this);
    _lifecycle = ConnectionLifecycle(
      name: 'TransportRelayClient',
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
                    RelayMessage.fromJson(json) ?? Message.fromJson(json),
              ),
        ),
        compressor: compressor ?? NoCompression.instance,
      ),
      openingType: RelayMessageType.relayHello,
      open: _performJoin,
      reconnect: connect,
      ping: _sendPing,
      onConnected: () {
        for (final plugin in plugins) {
          plugin.onConnected();
        }
      },
      onDisconnected: () {
        for (final plugin in plugins) {
          plugin.onDisconnected();
        }
      },
      reconnectDelay: _reconnectDelay,
      maxReconnectAttempts: maxReconnectAttempts,
      pingInterval: pingInterval ?? Protocol.pingInterval,
      pingTimeout: pingTimeout ?? Protocol.pingTimeout,
      maxBufferSize: maxBufferSize ?? Protocol.maxBufferSize,
      maxFrameSize: maxFrameSize ?? Protocol.maxFrameSize,
      maxMessageSize: maxMessageSize ?? Protocol.maxMessageSize,
      reportFault: reportSyncFault,
      onConnectionLost: _syncManager.onConnectionLost,
    );

    messages.listen(_handleMessage);
  }

  @override
  final CRDTDocument document;

  /// Author of the document
  @override
  final PeerId author;

  /// Maximum reconnect attempts, `null` retries forever.
  final int? maxReconnectAttempts;

  @override
  String? get sessionId => _lifecycle.sessionId;

  /// Sync manager
  late final RelaySyncManager _syncManager;

  @override
  int get pendingChangesCount => _syncManager.pendingChangesCount;

  @override
  int get lastKnownSeq => _syncManager.lastKnownSeq;

  late final ConnectionLifecycle _lifecycle;

  /// Maximum time to wait for the welcome after sending the hello.
  ///
  /// Injectable because some relay hosts (e.g. serverless runtimes with
  /// cold starts) may need more headroom than the default.
  final Duration _handshakeTimeout;

  /// Base delay of the exponential reconnect backoff
  final Duration _reconnectBaseDelay;

  /// Maximum delay of the exponential reconnect backoff
  final Duration _reconnectMaxDelay;

  /// Maximum random jitter added to every reconnect delay
  final Duration _reconnectJitter;

  /// Randomness for the reconnect jitter
  final Random _random;

  @override
  Stream<Message> get messages => _lifecycle.messages;

  /// Connect to the relay
  ///
  /// Returns true if the connection is successful, false otherwise
  ///
  /// 1. Setup the [Transport] for the connection
  /// 1. Start listening for incoming data
  /// 1. Join the room (hello/welcome exchange)
  /// 1. Start the ping timer
  ///
  /// If the join is successful then incoming messages are handled
  /// by [messages] stream.
  ///
  /// If the join fails then the client will attempt to reconnect.
  @override
  Future<bool> connect() => _lifecycle.connect();

  @override
  Future<void> disconnect() => _lifecycle.disconnect();

  /// Send a message to the relay
  ///
  /// If [attemptReconnect] is true, then the client will attempt to reconnect
  /// on connection error
  @override
  Future<void> sendMessage(
    Message message, {
    bool attemptReconnect = true,
  }) =>
      _lifecycle.send(message, attemptReconnect: attemptReconnect);

  /// Enqueue [change] for the relay.
  ///
  /// The change is delivered at-least-once: it leaves the queue only when
  /// the relay acknowledges it, surviving reconnects in between.
  @override
  Future<void> sendChange(Change change) async {
    _syncManager.enqueue(change);
  }

  @override
  Future<void> requestSync() async {
    await _syncManager.requestState();
  }

  /// The delay before the reconnect attempt number [attempts]
  /// ([RelayProtocol.reconnectDelay]).
  Duration _reconnectDelay(int attempts) {
    return RelayProtocol.reconnectDelay(
      attempts,
      baseDelay: _reconnectBaseDelay,
      maxDelay: _reconnectMaxDelay,
      jitter: _reconnectJitter,
      random: _random,
    );
  }

  Future<void> _sendPing() async {
    // Unlike the CRDT-aware protocol, no version vector is reported:
    // the relay could not interpret it.
    final pingMessage = Message.ping(
      documentId: document.documentId,
      timestamp: DateTime.now().millisecondsSinceEpoch,
    );
    await sendMessage(pingMessage);
  }

  /// Joins the room: sends a hello and waits for the welcome.
  ///
  /// Returns true if the join is successful, false otherwise.
  ///
  /// [_handshakeTimeout] is the maximum time to wait for the welcome.
  Future<bool> _performJoin() {
    final hello = RelayHelloMessage(
      documentId: document.documentId,
      author: author,
      acceptsFragments: true,
    );

    return handshake.perform(
      // do not attempt to reconnect on join error
      // because the reconnect will handle it.
      send: () => sendMessage(hello, attemptReconnect: false),
      timeout: _handshakeTimeout,
    );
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

    for (final plugin in plugins) {
      plugin.onMessage(message);
    }

    if (message is RelayWelcomeMessage) {
      return _handleWelcome(message);
    }
    if (message is RelayAckMessage) {
      return _syncManager.onAck(message);
    }
    if (message is RelayChangesMessage) {
      return _syncManager.onChanges(message);
    }
    if (message is PingMessage) {
      return _handlePingMessage(message);
    }
    if (message is PongMessage) {
      return _lifecycle.recordPong();
    }
    if (message is ErrorMessage) {
      return handleErrorMessage(message);
    }
  }

  /// Handles the welcome
  ///
  /// Completes the join and merges the served room state into the document.
  /// A welcome can also answer a [RelayStateRequestMessage] on an already
  /// joined connection: only the state import runs in that case.
  Future<void> _handleWelcome(RelayWelcomeMessage message) async {
    if (refuseServerProtocolMismatch(message.protocolVersion)) {
      return;
    }

    _lifecycle
      ..sessionId = message.sessionId
      ..peerAcceptsFragments = message.acceptsFragments;

    // Complete the join first so that the sync manager can send messages
    handshake.succeed();

    // The join is already marked successful, so nothing else would report a
    // failed import: the client would look connected while the sync manager
    // refuses to push, and every local edit would queue for good. Rejoining
    // serves the same room state, so the status stays `error` instead of
    // starting a loop. Read `lastFault` for the reason.
    if (!await _syncManager.onWelcome(message)) {
      updateConnectionStatus(ConnectionStatus.error);
    }
  }

  Future<void> _handlePingMessage(PingMessage message) async {
    final pongMessage = PongMessage(
      documentId: document.documentId,
      originalTimestamp: message.timestamp,
      responseTimestamp: DateTime.now().millisecondsSinceEpoch,
    );
    await sendMessage(pongMessage);
  }

  @override
  void dispose() {
    unawaited(disconnect());

    for (final plugin in plugins) {
      plugin.dispose();
    }

    closeClientStreams();
    _lifecycle.dispose();
    // Not awaited: `dispose` is synchronous, and the flag inside is set before
    // the first await, so nothing more reaches this client either way.
    unawaited(_syncManager.dispose());
  }
}
