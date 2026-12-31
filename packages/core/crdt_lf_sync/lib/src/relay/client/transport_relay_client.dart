// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/server_link.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/plugin/client.dart';
import 'package:crdt_lf_sync/src/common/plugin/protocol_codec.dart';
import 'package:crdt_lf_sync/src/relay/client/relay_client.dart';
import 'package:crdt_lf_sync/src/relay/client/relay_sync_manager.dart';
import 'package:crdt_lf_sync/src/relay/common/common.dart';

/// The client of the relay mode, on any transport.
///
/// Reconnects with exponential backoff plus jitter
/// ([RelayProtocol.reconnectBaseDelay], doubled per attempt up to
/// [RelayProtocol.reconnectMaxDelay]), and retries forever by default
/// ([maxReconnectAttempts] can bound it).
///
/// {@macro transport_client}
class TransportRelayClient extends RelayClient {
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
  }) : this.test(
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
  }) {
    _syncManager = RelaySyncManager(
      document: document,
      client: this,
      maxMessageSize: maxMessageSize,
    );
    final jitterSource = random ?? Random();
    _link = ServerLink(
      name: 'TransportRelayClient',
      client: this,
      handshake: handshake,
      send: sendMessage,
      connect: connect,
      disconnect: disconnect,
      updateStatus: updateConnectionStatus,
      handleError: handleErrorMessage,
      transportFactory: transportFactory,
      codec: messageCodec ?? jsonProtocolCodec(RelayMessage.fromJson),
      compressor: compressor,
      openingType: RelayMessageType.relayHello,
      opening: _opening,
      ping: _ping,
      onMessage: _handleMessage,
      onConnectionLost: _syncManager.onConnectionLost,
      reconnectDelay: (attempts) => RelayProtocol.reconnectDelay(
        attempts,
        baseDelay: reconnectBaseDelay ?? RelayProtocol.reconnectBaseDelay,
        maxDelay: reconnectMaxDelay ?? RelayProtocol.reconnectMaxDelay,
        jitter: reconnectJitter ?? RelayProtocol.reconnectJitter,
        random: jitterSource,
      ),
      maxReconnectAttempts: maxReconnectAttempts,
      // Some relay hosts, such as serverless ones with cold starts, need more
      // than the default.
      handshakeTimeout: handshakeTimeout,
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

  /// Maximum reconnect attempts, `null` retries forever.
  final int? maxReconnectAttempts;

  @override
  String? get sessionId => _link.lifecycle.sessionId;

  /// Sync manager
  late final RelaySyncManager _syncManager;

  @override
  int get pendingChangesCount => _syncManager.pendingChangesCount;

  @override
  int get lastKnownSeq => _syncManager.lastKnownSeq;

  late final ServerLink _link;

  @override
  Stream<Message> get messages => _link.lifecycle.messages;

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
  Future<bool> connect() => _link.lifecycle.connect();

  @override
  Future<void> disconnect() => _link.lifecycle.disconnect();

  /// Send a message to the relay
  ///
  /// If [attemptReconnect] is true, then the client will attempt to reconnect
  /// on connection error
  @override
  Future<void> sendMessage(
    Message message, {
    bool attemptReconnect = true,
  }) =>
      _link.lifecycle.send(message, attemptReconnect: attemptReconnect);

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

  // Unlike the CRDT-aware protocol, no version vector is reported:
  // the relay could not interpret it.
  Message _ping() => Message.ping(
        documentId: document.documentId,
        timestamp: clock.now().millisecondsSinceEpoch,
      );

  Message _opening() {
    // A message of the last connection can be handled after its loss.
    _syncManager.onConnectionLost();
    return RelayHelloMessage(
      documentId: document.documentId,
      author: author,
      acceptsFragments: true,
    );
  }

  FutureOr<void> _handleMessage(Message message) {
    if (message is RelayWelcomeMessage) {
      return _handleWelcome(message);
    }
    if (message is RelayAckMessage) {
      return _syncManager.onAck(message);
    }
    if (message is RelayChangesMessage) {
      _syncManager.onChanges(message);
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

    _link.lifecycle.sessionId = message.sessionId;

    // Complete the join first so that the sync manager can send messages
    handshake.succeed();

    // The join is already marked successful, so nothing else would report a
    // failed import: the client would look connected while the sync manager
    // refuses to push, and every local edit would queue for good. Rejoining
    // serves the same room state, so the status stays `error` instead of
    // starting a loop. Read `lastFault` for the reason.
    await _link.lifecycle.importServedState(
      () => _syncManager.onWelcome(message),
      laterFailureIsError: true,
    );
  }

  @override
  void dispose() {
    _link.dispose(closeStreams: closeClientStreams);
    // Not awaited: `dispose` is synchronous, and the flag inside is set before
    // the first await, so nothing more reaches this client either way.
    unawaited(_syncManager.dispose());
  }
}
