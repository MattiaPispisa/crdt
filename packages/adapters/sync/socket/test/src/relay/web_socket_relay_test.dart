// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync/web_socket_relay_client.dart';
import 'package:crdt_socket_sync/web_socket_relay_server.dart';
import 'package:sync_test_infrastructure/io.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../utils/real_socket.dart';

void main() {
  group('WebSocket relay over a real loopback socket', () {
    test('a change larger than maxBufferSize reaches the other client',
        () async {
      const roomId = 'real-socket-room';
      const handlerId = 'content';
      const maxBufferSize = 8 * 1024;
      const maxFrameSize = 2048;
      final text = 'x' * 2000;

      final store = InMemoryRelayStore();
      final server = WebSocketRelayServer(
        serverFactory: () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        store: store,
        maxBufferSize: maxBufferSize,
        maxFrameSize: maxFrameSize,
      );
      expect(await server.start(), isTrue);

      WebSocketRelayClient newClient() {
        final document = CRDTDocument(
          peerId: PeerId.generate(),
          documentId: roomId,
        );
        return WebSocketRelayClient(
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

      final sent = CRDTFugueTextHandler(client1.document, handlerId)
        ..insert(0, text);
      final received = CRDTFugueTextHandler(client2.document, handlerId);

      await waitFor(client2.document.updates, () => received.value.isNotEmpty);
      expect(received.value, text);
      expect(await store.logLength(roomId), 1);

      received.insert(text.length, 'reply');
      await waitFor(client1.document.updates, () => sent.value != text);
      expect(sent.value, '${text}reply');
      expect(await store.logLength(roomId), 2);
    });

    test(
        'a connection the server closes is opened again, and what was '
        'written offline arrives', () async {
      const roomId = 'real-socket-room';
      const handlerId = 'content';

      final transformer = RecordingTransformer();
      final server = WebSocketRelayServer.test(
        serverFactory: () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        serverTransformer: transformer,
        store: InMemoryRelayStore(),
      );
      expect(await server.start(), isTrue);

      WebSocketRelayClient newClient() {
        final document = CRDTDocument(
          peerId: PeerId.generate(),
          documentId: roomId,
        );
        return WebSocketRelayClient(
          url: 'ws://${server.host}:${server.port}',
          document: document,
          author: document.peerId,
          reconnectBaseDelay: const Duration(milliseconds: 10),
          reconnectMaxDelay: const Duration(milliseconds: 40),
          reconnectJitter: Duration.zero,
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
      final handler1 = CRDTFugueTextHandler(client1.document, handlerId);
      final handler2 = CRDTFugueTextHandler(client2.document, handlerId);

      final dropped = client1.connectionStatus
          .firstWhere((status) => status == ConnectionStatus.reconnecting);
      await transformer.sockets.first.close(4001, 'kicked');
      await dropped.timeout(limit);

      final queued = client1.document.localChanges.first;
      handler1.insert(0, 'offline');
      await queued;
      expect(client1.pendingChangesCount, greaterThan(0));

      await waitFor(client2.document.updates, () => handler2.value.isNotEmpty);
      expect(handler2.value, 'offline');

      // The reply comes after the ack, on the same new connection.
      handler2.insert(handler2.value.length, ' reply');
      await waitFor(
        client1.document.updates,
        () => handler1.value != 'offline',
      );
      expect(handler1.value, 'offline reply');
      expect(client1.pendingChangesCount, 0);
      expect(transformer.sockets, hasLength(3));
    });
  });
}
