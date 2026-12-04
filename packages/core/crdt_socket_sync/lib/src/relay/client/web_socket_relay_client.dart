// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/relay_client.dart';
import 'package:crdt_socket_sync/src/common/client/web_socket/channel_connector.dart';

/// [TransportRelayClient] over a WebSocket.
class WebSocketRelayClient extends TransportRelayClient {
  /// Constructor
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
    super.maxReconnectAttempts,
    super.reconnectBaseDelay,
    super.reconnectMaxDelay,
    super.reconnectJitter,
    super.plugins,
  }) : super(connector: WebSocketChannelConnector(url));

  /// Constructor for testing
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
    super.maxReconnectAttempts,
    super.reconnectBaseDelay,
    super.reconnectMaxDelay,
    super.reconnectJitter,
    super.random,
    super.plugins,
  }) : super.test();

  /// WebSocket relay server URL
  final String url;
}
