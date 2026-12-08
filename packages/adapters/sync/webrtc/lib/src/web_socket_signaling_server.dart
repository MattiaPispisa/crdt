// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';

import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:crdt_webrtc_sync/src/web_socket_connector.dart';
import 'package:meta/meta.dart';
import 'package:web_socket_channel/io.dart';

/// A [SignalingHost] that serves WebSockets on a `dart:io` [HttpServer] of
/// its own.
class WebSocketSignalingServer extends SignalingHost {
  /// Serves on [port] of [address] (a `String` or an [InternetAddress], all
  /// IPv4 interfaces by default). With [path], only WebSockets opened on it
  /// are accepted. Port `0` picks a free one: read it from [port] after
  /// [start].
  WebSocketSignalingServer({
    required int port,
    Object address = '0.0.0.0',
    this.path,
    super.maxPeers,
    super.maxPayloadSize,
    super.authorize,
    super.maxBufferSize,
  })  : _bindPort = port,
        _bindAddress = address {
    final path = this.path;
    if (path != null && !path.startsWith('/')) {
      throw ArgumentError.value(
        path,
        'path',
        '[WebSocketSignalingServer] must start with "/"',
      );
    }
  }

  /// The only path WebSockets are accepted on; `null` accepts any path.
  final String? path;

  final int _bindPort;
  final Object _bindAddress;
  HttpServer? _httpServer;

  // Shared by concurrent starts, so only one server binds and listens.
  Future<HttpServer>? _binding;
  HttpServer? _listening;

  /// The address the server listens on; `''` while it is not running.
  String get host => _httpServer?.address.host ?? '';

  /// The port the server listens on; `0` while it is not running.
  int get port => _httpServer?.port ?? 0;

  @protected
  @override
  String get debugLabel => 'WebSocketSignalingServer';

  @protected
  @override
  String get startedMessage => 'Signaling server started on $host:$port';

  @protected
  @override
  bool get ownsTransport => true;

  @protected
  @override
  Future<void> onStart() async {
    final binding = _binding ??= HttpServer.bind(_bindAddress, _bindPort);
    try {
      _httpServer = await binding;
    } catch (_) {
      _binding = null;
      rethrow;
    }
  }

  @protected
  @override
  Future<void> onStarted() async {
    final server = _httpServer!;
    if (!identical(_listening, server)) {
      _listening = server;
      server.listen(_handleRequest);
    }
  }

  @protected
  @override
  Future<void> onStop() async {
    final server = _httpServer;
    _httpServer = null;
    _binding = null;
    _listening = null;
    await server?.close(force: true);
  }

  void _handleRequest(HttpRequest request) {
    final path = this.path;
    if (path != null && request.uri.path != path) {
      _answer(request, HttpStatus.notFound);
      return;
    }
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      _answer(request, HttpStatus.badRequest);
      return;
    }
    unawaited(_upgrade(request));
  }

  Future<void> _upgrade(HttpRequest request) async {
    final WebSocket socket;
    try {
      socket = await WebSocketTransformer.upgrade(request);
    } catch (_) {
      // The transformer already answered the request.
      return;
    }
    acceptConnection(WebSocketConnection(IOWebSocketChannel(socket)));
  }
}

void _answer(HttpRequest request, int status) {
  request.response.statusCode = status;
  unawaited(request.response.close());
}
