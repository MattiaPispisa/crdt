// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:crdt_socket_sync/web_socket_server.dart';

/// The default transformer, keeping the server side of every upgraded socket.
class RecordingTransformer extends DefaultWebSocketServerTransformer {
  final sockets = <WebSocket>[];

  @override
  Future<WebSocket> upgrade(HttpRequest request) async {
    final socket = await super.upgrade(request);
    sockets.add(socket);
    return socket;
  }
}
