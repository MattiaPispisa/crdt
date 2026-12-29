// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'package:crdt_socket_sync/src/common/client/web_socket/channel_connector.dart';
import 'package:crdt_socket_sync/src/common/server/web_socket/io_connection.dart';
import 'package:sync_test_infrastructure/io.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

void main() {
  runTransportConnectionConformanceTests(
    name: 'IoWebSocketConnection',
    sendAfterPeerCloseFails: false,
    connect: () async {
      final (url, upgraded) = await serveSocket();
      final client = await WebSocketChannelConnector('$url').connect();
      return (IoWebSocketConnection(await upgraded), client);
    },
  );
}
