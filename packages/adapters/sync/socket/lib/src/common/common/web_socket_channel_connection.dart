// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/transport.dart';
import 'package:crdt_socket_sync/src/common/common/frame.dart';
import 'package:web_socket_channel/status.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// [TransportConnection] over a [WebSocketChannel].
///
/// Works on both ends of the wire: a client channel opened with
/// [WebSocketChannel.connect], and a server channel handed over by an HTTP
/// framework **that already performed the upgrade** so
/// nothing here waits on [WebSocketChannel.ready] — the caller does that when
/// it opened the channel itself.
class WebSocketChannelConnection implements TransportConnection {
  /// Constructor
  WebSocketChannelConnection(this._channel) : _closed = false;

  /// The WebSocket channel
  final WebSocketChannel _channel;
  bool _closed;

  @override
  Stream<List<int>> get incoming {
    return _channel.stream.map(frameToBytes);
  }

  @override
  Future<void> send(List<int> data) async {
    _channel.sink.add(data);
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _channel.sink.close(normalClosure);
  }

  @override
  bool get isConnected => !_closed && _channel.closeCode == null;
}
