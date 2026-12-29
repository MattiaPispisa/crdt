// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync/src/common/client/web_socket/channel_connector.dart';
import 'package:crdt_socket_sync/web_socket_client.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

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

  group('the real WebSocket connector', () {
    test('a connection that cannot be opened fails as a connection', () async {
      // Port 1 has no listener, so this drives the actual
      // `WebSocketChannel.connect` path — every other test swaps in a mock
      // connector and never reaches it. What is pinned here is that a dead
      // endpoint is a failed `connect()`, not a thrown error the caller has to
      // catch.
      final document = CRDTDocument();
      CRDTListHandler<String>(document, 'todos', handlerType: 'todos');

      final client = WebSocketClient(
        url: 'ws://127.0.0.1:1',
        document: document,
        author: document.peerId,
      );
      addTearDown(client.dispose);

      await expectLater(client.connect(), completion(isFalse));
      expect(
        client.connectionStatusValue,
        isNot(ConnectionStatus.connected),
      );
    });
  });
}
