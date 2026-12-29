// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:crdt_lf_sync/central_server.dart';
import 'package:crdt_socket_sync/src/common/common/web_socket_strings.dart';
import 'package:crdt_socket_sync/src/common/server/web_socket/io_host.dart';
import 'package:crdt_socket_sync/src/common/server/web_socket/transformer.dart';
import 'package:meta/meta.dart';

/// WebSocket server implementation.
///
/// A [CentralSessionHost] that owns a `dart:io` [HttpServer]: it binds on
/// [start], upgrades every WebSocket request it receives and hands the socket
/// to the host. To serve the same protocol from an HTTP server you already
/// have, use [CentralSessionHost] directly and call
/// `acceptConnection` yourself.
class WebSocketServer extends CentralSessionHost
    with IoWebSocketHost<CentralClientSession> {
  /// Constructor
  ///
  /// The parameters are those of [CentralSessionHost.new].
  WebSocketServer({
    required Future<HttpServer> Function() serverFactory,
    required super.serverRegistry,
    super.compressor,
    super.messageCodec,
    super.maxBufferSize,
    super.maxFrameSize,
    super.maxMessageSize,
    super.plugins,
    super.alignedCompactAfter,
  })  : _serverFactory = serverFactory,
        _serverTransformer = DefaultWebSocketServerTransformer();

  /// Constructor for testing
  WebSocketServer.test({
    required Future<HttpServer> Function() serverFactory,
    required super.serverRegistry,
    super.compressor,
    WebSocketServerTransformer? serverTransformer,
    super.messageCodec,
    super.maxBufferSize,
    super.maxFrameSize,
    super.maxMessageSize,
    super.plugins,
    super.alignedCompactAfter,
  })  : _serverFactory = serverFactory,
        _serverTransformer =
            serverTransformer ?? DefaultWebSocketServerTransformer();

  final Future<HttpServer> Function() _serverFactory;

  final WebSocketServerTransformer _serverTransformer;

  @protected
  @override
  Future<HttpServer> Function() get serverFactory => _serverFactory;

  @protected
  @override
  WebSocketServerTransformer get serverTransformer => _serverTransformer;

  @protected
  @override
  String get debugLabel => 'WebSocketServer';

  @protected
  @override
  String get startedMessage => WebSocketStrings.serverStarted(host, port);

  @protected
  @override
  String get stoppedMessage => WebSocketStrings.serverStopped;
}
