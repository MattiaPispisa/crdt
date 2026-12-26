// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/relay_client.dart';
import 'package:crdt_socket_sync/src/common/client/web_socket/channel_connector.dart';

/// A [TransportRelayClient] that connects to the WebSocket relay at [url].
class WebSocketRelayClient extends TransportRelayClient {
  /// Syncs [document] as [author] through the relay at [url].
  WebSocketRelayClient({
    required this.url,
    required super.document,
    required super.author,
    super.compressor,
    super.messageCodec,
    super.pingInterval,
    super.pingTimeout,
    super.handshakeTimeout,
    super.maxBufferSize,
    super.maxFrameSize,
    super.maxMessageSize,
    super.maxReconnectAttempts,
    super.reconnectBaseDelay,
    super.reconnectMaxDelay,
    super.reconnectJitter,
    super.plugins,
  }) : super(connector: WebSocketChannelConnector(url));

  /// Syncs [document] over the [Transport]s that [transportFactory] builds;
  /// [url] is only stored. [random] drives the reconnect jitter.
  WebSocketRelayClient.test({
    required this.url,
    required super.document,
    required super.author,
    required super.transportFactory,
    super.compressor,
    super.messageCodec,
    super.pingInterval,
    super.pingTimeout,
    super.handshakeTimeout,
    super.maxBufferSize,
    super.maxFrameSize,
    super.maxMessageSize,
    super.maxReconnectAttempts,
    super.reconnectBaseDelay,
    super.reconnectMaxDelay,
    super.reconnectJitter,
    super.random,
    super.plugins,
  }) : super.test();

  /// The WebSocket relay URL, such as `ws://localhost:8080`.
  final String url;
}
