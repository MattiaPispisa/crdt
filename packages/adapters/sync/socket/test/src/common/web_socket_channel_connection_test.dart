// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'package:crdt_socket_sync/src/common/client/web_socket/channel_connector.dart';
import 'package:crdt_socket_sync/src/common/common/web_socket_channel_connection.dart';
import 'package:sync_test_infrastructure/io.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/io.dart';

void main() {
  runTransportConnectionConformanceTests(
    name: 'WebSocketChannelConnection of a server',
    sendAfterPeerCloseFails: false,
    connect: () async {
      final (url, upgraded) = await serveSocket();
      final client = await WebSocketChannelConnector('$url').connect();
      return (
        WebSocketChannelConnection(IOWebSocketChannel(await upgraded)),
        client,
      );
    },
  );
}
