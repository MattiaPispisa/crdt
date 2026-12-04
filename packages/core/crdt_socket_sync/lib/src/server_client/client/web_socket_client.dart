// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/client.dart';
import 'package:crdt_socket_sync/src/common/client/web_socket/channel_connector.dart';

/// [TransportClient] over a WebSocket.
class WebSocketClient extends TransportClient {
  /// Constructor
  WebSocketClient({
    required this.url,
    required super.document,
    required super.author,
    super.compressor,
    super.messageCodec,
    super.pingInterval,
    super.pingTimeout,
    super.maxBufferSize,
    super.plugins,
    super.capabilities,
  }) : super(connector: WebSocketChannelConnector(url));

  /// Constructor for testing
  WebSocketClient.test({
    required this.url,
    required super.document,
    required super.author,
    required super.transportFactory,
    super.compressor,
    super.messageCodec,
    super.pingInterval,
    super.pingTimeout,
    super.maxBufferSize,
    super.plugins,
    super.capabilities,
  }) : super.test();

  /// WebSocket server URL
  final String url;
}
