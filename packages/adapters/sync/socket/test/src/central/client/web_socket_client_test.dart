// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync/src/common/client/web_socket/channel_connector.dart';
import 'package:crdt_socket_sync/web_socket_client.dart';
import 'package:crdt_socket_sync/web_socket_server.dart';
import 'package:sync_test_infrastructure/io.dart';
import 'package:test/test.dart';

void main() {
  group('WebSocketClient.test', () {
    test('dials through the transport factory, and only stores the url',
        () async {
      const documentId = 'document';
      const url = 'ws://127.0.0.1:1';
      final registry = InMemoryCRDTServerRegistry();
      await registry.addDocument(documentId);
      final server = WebSocketServer(
        serverFactory: () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        serverRegistry: registry,
      );
      addTearDown(server.dispose);
      expect(await server.start(), isTrue);

      final document = CRDTDocument(documentId: documentId);
      final client = WebSocketClient.test(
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
