// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_socket_sync/src/common/client/web_socket/channel_connector.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

void main() {
  runTransportConnectionConformanceTests(
    name: 'WebSocketChannelConnector',
    reportedCloseCode: 1000,
    sendAfterPeerCloseFails: false,
    connect: () async {
      final connector = WebSocketChannelConnector('${await openSocketPipe()}');
      return (await connector.connect(), await connector.connect());
    },
  );

  test('a connection that cannot be opened throws', () async {
    // No server listens on port 1.
    await expectLater(
      WebSocketChannelConnector('ws://127.0.0.1:1').connect(),
      throwsA(isA<WebSocketChannelException>()),
    );
  });
}
