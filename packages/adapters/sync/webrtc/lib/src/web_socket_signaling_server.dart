// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';

import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:crdt_webrtc_sync/src/signaling_strings.dart';
import 'package:crdt_webrtc_sync/src/web_socket_connector.dart';
import 'package:meta/meta.dart';
import 'package:web_socket_channel/io.dart';

/// The signaling server of `WebRtcPeerClient`, on a `dart:io` [HttpServer]
/// of its own.
///
/// It introduces the peers of each document to each other: one room per
/// document id. It forwards their WebRTC offers, answers and ICE candidates,
/// and never sees the document. It sees the room names, the peer ids and the
/// IP addresses of the peers. It serves `ws://`: for `wss://`, put it behind
/// a proxy that ends TLS. See
/// [Peer-to-peer](https://mattiapispisa.it/crdt/docs/connectors/sync/peer-to-peer).
///
/// ```dart
/// final server = WebSocketSignalingServer(port: 8080);
/// await server.start();
/// // ...
/// await server.dispose();
/// ```
class WebSocketSignalingServer extends SignalingHost {
  /// Serves on [port] of [address] (a `String` or an [InternetAddress], all
  /// IPv4 interfaces by default). Port `0` picks a free one: read it from
  /// [port] after [start].
  ///
  /// With [path], only WebSockets opened on it are accepted; it starts with
  /// `/`, else this throws an [ArgumentError]. A room holds up to [maxPeers]
  /// peers. [authorize] runs on each join: see [SignalingAuthorize] to bind
  /// a token to a peer id. A signal payload longer than [maxPayloadSize]
  /// characters is refused.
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
  String get startedMessage => SignalingStrings.serverStarted(host, port);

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
      server.listen(
        _handleRequest,
        onError: (Object error, StackTrace stackTrace) {
          reportServerError(
            SignalingStrings.httpServerError(error),
            error,
            stackTrace,
          );
        },
      );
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
    try {
      final socket = await WebSocketTransformer.upgrade(request);
      acceptConnection(WebSocketConnection(IOWebSocketChannel(socket)));
    } catch (error, stackTrace) {
      reportServerError(
        SignalingStrings.upgradeFailed(error),
        error,
        stackTrace,
      );
    }
  }
}

void _answer(HttpRequest request, int status) {
  request.response.statusCode = status;
  request.response.close().ignore();
}
