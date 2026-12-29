// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync/web_socket_client.dart';
import 'package:crdt_socket_sync/web_socket_server.dart';
import 'package:sync_test_infrastructure/io.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import 'utils/real_socket.dart';

void main() {
  group('WebSocket over a real loopback socket', () {
    test(
        'a change larger than maxBufferSize reaches the server '
        'and the other client', () async {
      const documentId = 'real-socket-document';
      const listId = 'list';
      const maxBufferSize = 8 * 1024;
      const maxFrameSize = 2048;
      final item = 'x' * (maxBufferSize * 2);

      final registry = InMemoryCRDTServerRegistry();
      await registry.addDocument(documentId);
      final server = WebSocketServer(
        serverFactory: () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        serverRegistry: registry,
        maxBufferSize: maxBufferSize,
        maxFrameSize: maxFrameSize,
      );
      expect(await server.start(), isTrue);

      WebSocketClient newClient() {
        final document = CRDTDocument(
          peerId: PeerId.generate(),
          documentId: documentId,
        );
        return WebSocketClient(
          url: 'ws://${server.host}:${server.port}',
          document: document,
          author: document.peerId,
          maxBufferSize: maxBufferSize,
          maxFrameSize: maxFrameSize,
        );
      }

      final client1 = newClient();
      final client2 = newClient();
      addTearDown(() async {
        client1.dispose();
        client2.dispose();
        await server.dispose();
      });

      expect(await client1.connect(), isTrue);
      expect(await client2.connect(), isTrue);

      CRDTListHandler<String>(client1.document, listId, handlerType: listId)
          .insert(0, item);
      final received = CRDTListHandler<String>(
        client2.document,
        listId,
        handlerType: listId,
      );

      await waitFor(client2.document.updates, () => received.value.isNotEmpty);

      expect(received.value, [item]);
      expect(
        (await registry.getDocument(documentId))!.exportChanges(),
        hasLength(1),
      );
    });

    for (final (code, reason) in [(4001, 'kicked'), (1000, 'bye')]) {
      test('a close with code $code reaches the client fault, once', () async {
        const documentId = 'real-socket-document';

        final registry = InMemoryCRDTServerRegistry();
        await registry.addDocument(documentId);
        final transformer = RecordingTransformer();
        final server = WebSocketServer.test(
          serverFactory: () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
          serverRegistry: registry,
          serverTransformer: transformer,
        );
        expect(await server.start(), isTrue);

        final document = CRDTDocument(
          peerId: PeerId.generate(),
          documentId: documentId,
        );
        final client = WebSocketClient(
          url: 'ws://${server.host}:${server.port}',
          document: document,
          author: document.peerId,
        );
        addTearDown(() async {
          client.dispose();
          await server.dispose();
        });
        final faults = <SyncFault>[];
        client.faults.listen(faults.add);
        expect(await client.connect(), isTrue);

        final reconnected = client.connectionStatus
            .skipWhile((status) => status != ConnectionStatus.reconnecting)
            .firstWhere((status) => status == ConnectionStatus.connected);
        await transformer.sockets.single.close(code, reason);
        await reconnected.timeout(limit);

        expect(faults, hasLength(1));
        expect(faults.single.kind, SyncFaultKind.connection);
        expect(
          faults.single.error,
          isA<TransportClosedException>()
              .having((e) => e.code, 'code', code)
              .having((e) => e.reason, 'reason', reason),
        );
        expect(faults.single.stackTrace, isNotNull);

        final served = (await registry.getDocument(documentId))!;
        final servedList =
            CRDTListHandler<String>(served, 'list', handlerType: 'list');
        CRDTListHandler<String>(document, 'list', handlerType: 'list')
            .insert(0, 'after');
        await waitFor(served.updates, () => servedList.value.isNotEmpty);
        expect(servedList.value, ['after']);
      });
    }
  });
}
