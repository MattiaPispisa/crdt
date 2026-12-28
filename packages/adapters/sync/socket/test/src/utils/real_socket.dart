// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync/web_socket_server.dart';

/// How long a test waits for an event of a real socket.
const limit = Duration(seconds: 10);

/// Waits until an update of [document] makes [done] true.
Future<void> waitFor(CRDTDocument document, bool Function() done) async {
  if (done()) {
    return;
  }
  await document.updates.firstWhere((_) => done()).timeout(limit);
}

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
