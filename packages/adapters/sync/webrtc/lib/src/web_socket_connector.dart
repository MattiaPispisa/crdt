// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf_sync/transport.dart'
    show TransportClosedException, TransportConnection, TransportConnector;
import 'package:crdt_webrtc_sync/src/signaling_strings.dart';
import 'package:web_socket_channel/status.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// A [TransportConnector] that opens a WebSocket to a signaling server.
class WebSocketSignalingConnector implements TransportConnector {
  /// Connects to [url], such as `ws://localhost:8080`.
  WebSocketSignalingConnector(this.url);

  /// The URL of the signaling server.
  final String url;

  /// Returns once the WebSocket is open; throws when it cannot open.
  @override
  Future<TransportConnection> connect() async {
    final channel = WebSocketChannel.connect(Uri.parse(url));
    await channel.ready;
    return _ClientConnection(channel);
  }
}

/// A [TransportConnection] over a [WebSocketChannel], on either end.
class WebSocketConnection implements TransportConnection {
  /// Wraps [_channel], already open.
  WebSocketConnection(this._channel);

  final WebSocketChannel _channel;
  bool _closed = false;

  @override
  Stream<List<int>> get incoming => _channel.stream.map(_toBytes);

  @override
  Future<void> send(List<int> data) async {
    if (!isConnected) {
      throw StateError(SignalingStrings.connectionClosed);
    }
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

/// A [WebSocketConnection] whose [incoming] ends with the close code and
/// reason of the channel, as a [TransportClosedException].
class _ClientConnection extends WebSocketConnection {
  _ClientConnection(super._channel);

  @override
  Stream<List<int>> get incoming {
    return super.incoming.transform(
      StreamTransformer.fromHandlers(
        handleDone: (sink) {
          sink
            ..addError(
              TransportClosedException(
                code: _channel.closeCode,
                reason: _channel.closeReason,
              ),
              StackTrace.current,
            )
            ..close();
        },
      ),
    );
  }
}

List<int> _toBytes(Object? data) {
  if (data is List<int>) {
    return data;
  }
  if (data is String) {
    return utf8.encode(data);
  }
  throw const FormatException(
    SignalingStrings.unreadableFrame,
  );
}
