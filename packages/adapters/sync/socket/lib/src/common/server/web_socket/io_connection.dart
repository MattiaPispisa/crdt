// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:crdt_lf_sync/transport.dart';
import 'package:crdt_socket_sync/src/common/common/frame.dart';
import 'package:web_socket_channel/status.dart';

/// [TransportConnection] over a server-side **`dart:io`** [WebSocket].
class IoWebSocketConnection implements TransportConnection {
  /// Constructor
  IoWebSocketConnection(this._webSocket) : _closed = false;

  /// The WebSocket
  final WebSocket _webSocket;
  bool _closed;

  @override
  Stream<List<int>> get incoming {
    return _webSocket.map(frameToBytes);
  }

  @override
  Future<void> send(List<int> data) async {
    _webSocket.add(data);
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _webSocket.close(normalClosure);
  }

  @override
  bool get isConnected => !_closed && _webSocket.readyState == WebSocket.open;
}
