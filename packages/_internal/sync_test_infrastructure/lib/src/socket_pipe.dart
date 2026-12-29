// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';

import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/status.dart';

/// Joins the WebSocket clients of a loopback port two by two: what one sends,
/// its close included, reaches the other. Returns the port and stops with
/// [close].
class SocketPipe {
  SocketPipe._(this._server) {
    _server.transform(WebSocketTransformer()).listen(_join);
  }

  /// Serves on a free port.
  static Future<SocketPipe> bind() async =>
      SocketPipe._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  WebSocket? _waiting;

  /// The port the clients dial.
  int get port => _server.port;

  /// Stops serving.
  Future<void> close() => _server.close(force: true);

  void _join(WebSocket socket) {
    final other = _waiting;
    if (other == null) {
      _waiting = socket;
      return;
    }
    _waiting = null;
    _forward(socket, other);
    _forward(other, socket);
  }

  void _forward(WebSocket from, WebSocket to) {
    from.listen(
      to.add,
      onDone: () {
        final code = from.closeCode ?? normalClosure;
        unawaited(to.close(code < 3000 ? normalClosure : code));
      },
    );
  }
}

/// Runs a [SocketPipe] for a test on any platform (see `spawnHybridUri`) and
/// sends its port.
Future<void> hybridMain(StreamChannel<Object?> channel) async {
  final pipe = await SocketPipe.bind();
  channel.sink.add(pipe.port);
  await channel.stream.drain<void>();
  await pipe.close();
}
