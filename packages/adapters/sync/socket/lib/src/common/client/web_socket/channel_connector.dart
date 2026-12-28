// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/transport.dart';
import 'package:crdt_socket_sync/src/common/common/web_socket_channel_connection.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// [TransportConnector] that connects using [WebSocketChannel.connect].
class WebSocketChannelConnector implements TransportConnector {
  /// Constructor
  WebSocketChannelConnector(this.url);

  /// The WebSocket server URL
  final String url;

  @override
  Future<TransportConnection> connect() async {
    final channel = WebSocketChannel.connect(Uri.parse(url));

    await channel.ready;

    return _ClientChannelConnection(channel);
  }
}

/// A [WebSocketChannelConnection] whose [incoming] ends with the close code
/// and reason of the channel, as a [TransportClosedException].
class _ClientChannelConnection extends WebSocketChannelConnection {
  _ClientChannelConnection(this._clientChannel) : super(_clientChannel);

  final WebSocketChannel _clientChannel;

  @override
  Stream<List<int>> get incoming {
    return super.incoming.transform(
      StreamTransformer.fromHandlers(
        handleDone: (sink) {
          sink
            ..addError(
              TransportClosedException(
                code: _clientChannel.closeCode,
                reason: _clientChannel.closeReason,
              ),
              StackTrace.current,
            )
            ..close();
        },
      ),
    );
  }
}
