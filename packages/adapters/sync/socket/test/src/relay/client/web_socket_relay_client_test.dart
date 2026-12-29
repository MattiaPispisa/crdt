// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync/src/common/client/web_socket/channel_connector.dart';
import 'package:crdt_socket_sync/web_socket_relay_client.dart';
import 'package:crdt_socket_sync/web_socket_relay_server.dart';
import 'package:sync_test_infrastructure/io.dart';
import 'package:test/test.dart';

void main() {
  group('WebSocketRelayClient.test', () {
    test('dials through the transport factory, and only stores the url',
        () async {
      const documentId = 'room';
      const url = 'ws://127.0.0.1:1';
      final server = WebSocketRelayServer(
        serverFactory: () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      );
      addTearDown(server.dispose);
      expect(await server.start(), isTrue);

      final document = CRDTDocument(documentId: documentId);
      final client = WebSocketRelayClient.test(
        url: url,
        document: document,
        author: document.peerId,
        transportFactory: () => Transport.create(
          WebSocketChannelConnector('ws://${server.host}:${server.port}'),
        ),
      );
      addTearDown(client.dispose);

      expect(await client.connect().timeout(limit), isTrue);
      expect(client.url, url);
    });
  });
}
