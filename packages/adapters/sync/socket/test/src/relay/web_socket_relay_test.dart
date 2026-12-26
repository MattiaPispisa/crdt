// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync/web_socket_relay_client.dart';
import 'package:crdt_socket_sync/web_socket_relay_server.dart';
import 'package:test/test.dart';

import '../utils/stub.dart';

/// A relay client bound to the in-memory socket harness, with the knob to
/// point it to a new socket pair for reconnection tests.
class _ClientSetup {
  _ClientSetup(this.client, this.updateSocketIndex);

  final WebSocketRelayClient client;
  final void Function(int) updateSocketIndex;
}

void main() {
  group('WebSocket relay integration', () {
    const port = 8080;
    const roomId = 'room-1';
    const handlerId = 'content';

    final codec = JsonMessageCodec<Message>(
      toJson: (message) => message.toJson(),
      fromJson: (json) => RelayMessage.fromJson(json) ?? Message.fromJson(json),
    );

    late StreamController<HttpRequest> httpRequestController;
    late MockHttpServer mockHttpServer;
    late MockWebSocketTransformer mockWebSocketTransformer;
    late List<MockWebSocket> outgoingServerSockets;
    late List<MockWebSocket> incomingServerSockets;
    late StreamController<List<int>> serverMessagesSentController;
    late InMemoryRelayStore store;
    late WebSocketRelayServer server;
    late List<WebSocketRelayClient> clients;

    setUp(() {
      httpRequestController = StreamController<HttpRequest>.broadcast();
      mockHttpServer = MockHttpServer();
      mockWebSocketTransformer = MockWebSocketTransformer();
      outgoingServerSockets = [];
      incomingServerSockets = [];
      serverMessagesSentController = StreamController<List<int>>.broadcast();
      store = InMemoryRelayStore();
      clients = [];

      stubHttpServer(
        mockHttpServer: mockHttpServer,
        httpRequestController: httpRequestController,
      );
      stubWebSocket(
        mockWebSocketTransformer: mockWebSocketTransformer,
        serverSockets: outgoingServerSockets,
        clientSockets: incomingServerSockets,
        messagesSent: serverMessagesSentController,
      );
    });

    tearDown(() async {
      for (final client in clients) {
        client.dispose();
      }
      await server.dispose();
      await httpRequestController.close();
      await serverMessagesSentController.close();
    });

    Future<void> startServer() async {
      server = WebSocketRelayServer.test(
        serverFactory: () async => mockHttpServer,
        serverTransformer: mockWebSocketTransformer,
        store: store,
        messageCodec: codec,
      );
      expect(await server.start(), isTrue);
    }

    /// Add a client connection to the server
    /// (send an "upgrade request" to the server)
    Future<void> addClientConnection() async {
      httpRequestController.add(MockHttpRequest());
      await Future<void>.delayed(Duration.zero);
    }

    /// Setup a relay client connected to the server through a fresh
    /// in-memory socket pair.
    Future<_ClientSetup> setupClient({required String documentId}) async {
      await addClientConnection();
      var currentSocketIndex = outgoingServerSockets.length - 1;

      final document = CRDTDocument(
        peerId: PeerId.generate(),
        documentId: documentId,
      );

      final client = WebSocketRelayClient.test(
        url: 'ws://localhost:$port',
        document: document,
        author: document.peerId,
        messageCodec: codec,
        // Fast, deterministic reconnects for the tests.
        reconnectBaseDelay: const Duration(milliseconds: 10),
        reconnectMaxDelay: const Duration(milliseconds: 40),
        reconnectJitter: Duration.zero,
        transportFactory: () => Transport.create(
          MockTransportConnector(
            incoming: outgoingServerSockets[currentSocketIndex],
            outgoing: incomingServerSockets[currentSocketIndex],
          ),
        ),
      );
      clients.add(client);

      expect(await client.connect(), isTrue);

      return _ClientSetup(
        client,
        (int newIndex) => currentSocketIndex = newIndex,
      );
    }

    /// Polls [condition] until it holds or [timeout] expires.
    Future<void> waitUntil(
      FutureOr<bool> Function() condition, {
      Duration timeout = const Duration(seconds: 2),
      String? reason,
    }) async {
      final deadline = DateTime.now().add(timeout);
      while (!await condition()) {
        if (DateTime.now().isAfter(deadline)) {
          fail(reason ?? 'condition not met within $timeout');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    test('two clients converge through the relay', () async {
      await startServer();

      final setup1 = await setupClient(documentId: roomId);
      final setup2 = await setupClient(documentId: roomId);
      final handler1 = CRDTFugueTextHandler(setup1.client.document, handlerId);
      final handler2 = CRDTFugueTextHandler(setup2.client.document, handlerId);

      handler1.insert(0, 'hello');
      handler2.insert(0, 'world');

      await waitUntil(
        () =>
            handler1.value == handler2.value &&
            handler1.value.contains('hello') &&
            handler1.value.contains('world'),
        reason: 'concurrent inserts must converge on both clients',
      );

      // The relay persisted the blobs without interpreting them.
      expect(await store.logLength(roomId), greaterThan(0));
      expect(setup1.client.pendingChangesCount, 0);
      expect(setup2.client.pendingChangesCount, 0);
    });

    test('unacked changes survive a reconnect and reach the other client',
        () async {
      await startServer();

      final setup1 = await setupClient(documentId: roomId);
      final setup2 = await setupClient(documentId: roomId);
      final handler1 = CRDTFugueTextHandler(setup1.client.document, handlerId);
      final handler2 = CRDTFugueTextHandler(setup2.client.document, handlerId);

      final oldSocketIndex = outgoingServerSockets.length - 2;

      // Kill the current connection: reconnect attempts fail until a new
      // socket pair is provided below.
      final dropped = setup1.client.connectionStatus
          .firstWhere((status) => !status.isConnected);
      outgoingServerSockets[oldSocketIndex].simulateDisconnection();
      await dropped;

      // Edit while offline: the change is queued, not lost.
      handler1.insert(0, 'offline');
      await Future<void>.delayed(Duration.zero);
      expect(setup1.client.pendingChangesCount, greaterThan(0));

      // Bring the connection back through a fresh socket pair.
      await addClientConnection();
      setup1.updateSocketIndex(outgoingServerSockets.length - 1);

      await waitUntil(
        () => handler2.value == 'offline',
        reason: 'the queued change must be delivered after the reconnect',
      );
      expect(setup1.client.pendingChangesCount, 0);
    });
  });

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

      CRDTFugueTextHandler(client1.document, handlerId).insert(0, text);
      final received = CRDTFugueTextHandler(client2.document, handlerId);

      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (received.value.isEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      expect(received.value, text);
      expect(await store.logLength(roomId), 1);
    });
  });
}
