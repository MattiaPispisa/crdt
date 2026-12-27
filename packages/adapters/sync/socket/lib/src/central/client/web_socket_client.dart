// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_socket_sync/src/common/client/web_socket/channel_connector.dart';

/// A [TransportCentralClient] that connects to the WebSocket server at [url].
class WebSocketClient extends TransportCentralClient {
  /// Syncs [document] as [author] with the server at [url].
  WebSocketClient({
    required this.url,
    required super.document,
    required super.author,
    super.compressor,
    super.messageCodec,
    super.pingInterval,
    super.pingTimeout,
    super.maxBufferSize,
    super.maxFrameSize,
    super.maxMessageSize,
    super.plugins,
    super.capabilities,
  }) : super(connector: WebSocketChannelConnector(url));

  /// Syncs [document] over the [Transport]s that [transportFactory] builds;
  /// [url] is only stored.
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
    super.maxFrameSize,
    super.maxMessageSize,
    super.plugins,
    super.capabilities,
  }) : super.test();

  /// The WebSocket server URL, such as `ws://localhost:8080`.
  final String url;
}
