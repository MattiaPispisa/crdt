// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// ignore_for_file: avoid_redundant_argument_values - explicit test setup
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync/web_socket_client.dart';
import 'package:crdt_socket_sync/web_socket_server.dart';
import 'package:test/test.dart';

import 'utils/stub.dart';

void main() {
  /// This test verifies that the client and server
  /// can communicate with each other
  /// and is used to validate the infrastructure before the next group.
  ///
  /// The next group assumes communication works
  /// and focuses solely on message exchange logic.
  group('WebSocket Integration Tests', () {
    test(
        'should setup a communication between '
        'the client and the server', () async {
      const documentId = 'test-document-1';
      final clientPeerId = PeerId.generate();

      final codec = JsonMessageCodec<Message>(
        toJson: (message) => message.toJson(),
        fromJson: (json) =>
            CentralMessage.fromJson(json) ?? Message.fromJson(json),
      );

      const port = 8080;
      final httpServer = MockHttpServer();
      final httpRequestController = StreamController<HttpRequest>.broadcast();
      final registry = InMemoryCRDTServerRegistry();
      final mockWebSocketTransformer = MockWebSocketTransformer();
      final outgoingServerSockets = <MockWebSocket>[];
      final incomingServerSocket = <MockWebSocket>[];

      final serverMessagesSentController =
          StreamController<List<int>>.broadcast();
      final clientMessagesSentController =
          StreamController<List<int>>.broadcast();

      final serverMessagesSent = <Message>[];
      final clientMessagesSent = <Message>[];

      serverMessagesSentController.stream.listen((data) {
        final message = codec.decode(data);
        if (message != null) {
          serverMessagesSent.add(message);
        }
      });
      clientMessagesSentController.stream.listen((data) {
        final message = codec.decode(data);
        if (message != null) {
          clientMessagesSent.add(message);
        }
      });

      // Setup stubs
      stubHttpServer(
        mockHttpServer: httpServer,
        httpRequestController: httpRequestController,
        port: port,
      );
      stubWebSocket(
        mockWebSocketTransformer: mockWebSocketTransformer,
        serverSockets: outgoingServerSockets,
        clientSockets: incomingServerSocket,
        messagesSent: serverMessagesSentController,
      );

      // Create server with WebSocketServer.test
      final server = WebSocketServer.test(
        serverFactory: () async => httpServer,
        serverRegistry: registry,
        serverTransformer: mockWebSocketTransformer,
      );

      await registry.addDocument(documentId);
      final registryDoc = (await registry.getDocument(documentId))!;
      CRDTListHandler<String>(
        registryDoc,
        'test-list',
        handlerType: 'test-list',
      );

      await server.start();

      final webSocketCount = outgoingServerSockets.length;

      httpRequestController.add(MockHttpRequest());
      await Future<void>.delayed(Duration.zero);

      expect(
        outgoingServerSockets.length,
        webSocketCount + 1,
        reason: 'After upgrade request, the number of web sockets '
            'should be incremented by 1',
      );

      final clientDoc =
          CRDTDocument(peerId: clientPeerId, documentId: documentId);

      final client = WebSocketClient.test(
        url: 'ws://localhost:$port',
        document: clientDoc,
        author: clientPeerId,
        transportFactory: () => Transport.create(
          MockTransportConnector(
            incoming: outgoingServerSockets.last,
            outgoing: incomingServerSocket.last,
            messagesSent: clientMessagesSentController,
          ),
        ),
        messageCodec: codec,
      );

      expect(client.sessionId, isNull);

      final clientConnected = await client.connect();
      expect(clientConnected, isTrue);
      expect(client.sessionId, isNotNull);

      await Future<void>.delayed(Duration.zero);

      // Verify handshake messages were exchanged
      final handshakeRequests = clientMessagesSent
          .where((m) => m.type == CentralMessageType.handshakeRequest)
          .toList();
      final handshakeResponses = serverMessagesSent
          .where((m) => m.type == CentralMessageType.handshakeResponse)
          .toList();

      expect(
        handshakeRequests.length,
        1,
        reason: 'Client should send handshake request',
      );
      expect(
        handshakeResponses.length,
        1,
        reason: 'Server should respond to handshake request',
      );

      // Verify handshake request properties
      for (final request in handshakeRequests) {
        final handshakeRequest = request as HandshakeRequestMessage;
        expect(handshakeRequest.documentId, documentId);
        expect(handshakeRequest.versionVector, isNotNull);
      }

      // Verify handshake response properties
      for (final response in handshakeResponses) {
        final handshakeResponse = response as HandshakeResponseMessage;
        expect(handshakeResponse.documentId, documentId);
        expect(handshakeResponse.sessionId, isNotNull);
        expect(handshakeResponse.versionVector, isNotNull);
      }

      await expectLater(client.disconnect, returnsNormally);
      expect(client.dispose, returnsNormally);
      await expectLater(server.dispose, returnsNormally);

      await Future<void>.delayed(Duration.zero);

      expect(client.connectionStatusValue, ConnectionStatus.disconnected);
      expect(client.sessionId, isNull);
    });
  });

  group(
      'WebSocket integration test -'
      ' already connected', () {
    // document
    const documentId = 'd77712cf-ec51-4448-bc2e-bd8e6d72d741';
    const todoList = 'todo-list';

    // http
    const port = 8080;
    late StreamController<HttpRequest> httpRequestController;
    late MockHttpServer mockHttpServer;
    late MockWebSocketTransformer mockWebSocketTransformer;

    // registry
    late InMemoryCRDTServerRegistry registry;

    // server
    late WebSocketServer server;
    late List<MockWebSocket> outgoingServerSockets;
    late List<MockWebSocket> incomingServerSockets;
    late StreamController<List<int>> serverMessagesSentController;
    late List<Message> serverMessagesSent;
    late CRDTListHandler<Map<String, dynamic>> serverTodoListHandler;

    // clients
    late WebSocketClient client1;
    late StreamController<List<int>> client1MessagesSentController;
    late List<Message> client1MessagesSent;
    late CRDTListHandler<Map<String, dynamic>> client1TodoListHandler;

    late WebSocketClient client2;
    late StreamController<List<int>> client2MessagesSentController;
    late List<Message> client2MessagesSent;
    late CRDTListHandler<Map<String, dynamic>> client2TodoListHandler;

    Future<void> waitForClient1Status(ConnectionStatus expectedStatus) {
      return client1.connectionStatus
          .firstWhere((status) => status == expectedStatus);
    }

    /// Setup a client and connect it to the server
    /// (send an "upgrade request" to the server)
    Future<WebSocketClient> setupClient({
      required int clientCount,
      required PeerId peerId,
      required StreamController<List<int>> messagesSentController,
      required JsonMessageCodec<Message> codec,
    }) async {
      final webSocketCount = outgoingServerSockets.length;

      httpRequestController.add(MockHttpRequest());
      await Future<void>.delayed(Duration.zero);

      expect(
        outgoingServerSockets.length,
        webSocketCount + 1,
        reason: 'After upgrade request, the number of web sockets '
            'should be incremented by 1',
      );

      final clientDoc = CRDTDocument(
        peerId: peerId,
        documentId: documentId,
      );

      final socketIndex = clientCount - 1;

      final client = WebSocketClient.test(
        url: 'ws://localhost:$port',
        document: clientDoc,
        author: peerId,
        transportFactory: () => Transport.create(
          MockTransportConnector(
            incoming: outgoingServerSockets[socketIndex],
            outgoing: incomingServerSockets[socketIndex],
            messagesSent: messagesSentController,
          ),
        ),
        messageCodec: codec,
      );

      final clientConnected = await client.connect();
      expect(clientConnected, isTrue);

      return client;
    }

    List<_Todo> getTodoList(CRDTListHandler<Map<String, dynamic>> listHandler) {
      return listHandler.value.map(_Todo.fromJson).toList();
    }

    /// expect equals:
    /// - [client1TodoListHandler]
    /// - [client2TodoListHandler]
    /// - [serverTodoListHandler]
    void expectSameList() {
      expect(
        getTodoList(client1TodoListHandler),
        orderedEquals(getTodoList(client2TodoListHandler)),
        reason: 'client1 and client2 should have the same list',
      );
      expect(
        getTodoList(client1TodoListHandler),
        orderedEquals(getTodoList(serverTodoListHandler)),
        reason: 'client1 and server should have the same list',
      );
    }

    /// expect clients has same changes between each others
    /// and the changes length is `count`
    void expectSameChanges(int count) {
      final client1Changes = client1.document.exportChanges();
      expect(
        client1Changes.map((c) => c.id),
        orderedEquals(client2.document.exportChanges().map((c) => c.id)),
      );
      expect(client1Changes, hasLength(count));
    }

    setUp(() async {
      httpRequestController = StreamController<HttpRequest>.broadcast();
      mockWebSocketTransformer = MockWebSocketTransformer();

      outgoingServerSockets = [];
      incomingServerSockets = [];

      final codec = JsonMessageCodec<Message>(
        toJson: (message) => message.toJson(),
        fromJson: (json) =>
            CentralMessage.fromJson(json) ?? Message.fromJson(json),
      );

      void listenToMessages(
        StreamController<List<int>> messagesSent,
        List<Message> messages,
      ) {
        messagesSent.stream.listen((data) {
          final message = codec.decode(data);
          if (message != null) {
            messages.add(message);
          }
        });
      }

      serverMessagesSentController = StreamController<List<int>>.broadcast();
      serverMessagesSent = [];
      listenToMessages(serverMessagesSentController, serverMessagesSent);

      client1MessagesSentController = StreamController<List<int>>.broadcast();
      client1MessagesSent = [];
      listenToMessages(client1MessagesSentController, client1MessagesSent);

      client2MessagesSentController = StreamController<List<int>>.broadcast();
      client2MessagesSent = [];
      listenToMessages(client2MessagesSentController, client2MessagesSent);

      mockHttpServer = MockHttpServer();
      registry = InMemoryCRDTServerRegistry();

      stubHttpServer(
        mockHttpServer: mockHttpServer,
        httpRequestController: httpRequestController,
        port: port,
      );
      stubWebSocket(
        mockWebSocketTransformer: mockWebSocketTransformer,
        serverSockets: outgoingServerSockets,
        clientSockets: incomingServerSockets,
        messagesSent: serverMessagesSentController,
      );

      server = WebSocketServer.test(
        serverFactory: () async => mockHttpServer,
        serverRegistry: registry,
        serverTransformer: mockWebSocketTransformer,
      );

      await registry.addDocument(documentId);
      final registryDoc = (await registry.getDocument(documentId))!;
      serverTodoListHandler = CRDTListHandler(
        registryDoc,
        todoList,
        handlerType: todoList,
      );

      await server.start();

      client1 = await setupClient(
        clientCount: 1,
        peerId: PeerId.generate(),
        messagesSentController: client1MessagesSentController,
        codec: codec,
      );
      client1TodoListHandler = CRDTListHandler(
        client1.document,
        todoList,
        handlerType: todoList,
      );

      await Future<void>.delayed(Duration.zero);

      client2 = await setupClient(
        clientCount: 2,
        peerId: PeerId.generate(),
        messagesSentController: client2MessagesSentController,
        codec: codec,
      );
      client2TodoListHandler = CRDTListHandler(
        client2.document,
        todoList,
        handlerType: todoList,
      );

      await Future<void>.delayed(Duration.zero);
    });

    tearDown(() async {
      client1.dispose();
      client2.dispose();

      await server.stop();

      await registry.clear();
    });

    test('should handle communication between clients', () async {
      client1TodoListHandler.insert(
        0,
        const _Todo(text: 'Buy milk').toJson(),
      );
      await Future<void>.delayed(Duration.zero);

      final client1Changes = client1MessagesSent
          .where((m) => m.type == CentralMessageType.change)
          .toList();
      expect(client1Changes.length, 1);

      final serverChanges = serverMessagesSent
          .where((m) => m.type == CentralMessageType.change)
          .toList();
      expect(
        serverChanges.length,
        1,
        reason: 'Server should broadcast the change to all clients'
            ' except source message client (client1)',
      );

      final client2Changes = client2MessagesSent
          .where((m) => m.type == CentralMessageType.change)
          .toList();
      expect(
        client2Changes,
        isEmpty,
        reason: 'client2 only received the change; sending it back would '
            'cost a round-trip the server discards as already applied',
      );

      // The change still reached client2: that is what the broadcast is for.
      expectSameList();
      expectSameChanges(1);
    });

    test('should handshake when sync problems occurs', () async {
      outgoingServerSockets.first.simulateError();

      await waitForClient1Status(ConnectionStatus.reconnecting);
      await waitForClient1Status(ConnectionStatus.connected);

      await Future<void>.delayed(Duration.zero);

      // After reconnection, handshake should be sent
      final client1Handshake = client1MessagesSent
          .where((m) => m.type == CentralMessageType.handshakeRequest)
          .toList();
      expect(
        client1Handshake.length,
        2,
        reason: 'a handshake request should be sent after sync problems',
      );
      final serverHandshake = serverMessagesSent
          .where((m) => m.type == CentralMessageType.handshakeResponse)
          .toList();
      expect(
        serverHandshake.length,
        3,
        reason: 'one handshake per client and one'
            ' after sync problems with client1',
      );
    });
  });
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

      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (received.value.isEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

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
        final transformer = _RecordingTransformer();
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
        await reconnected;

        expect(faults, hasLength(1));
        expect(faults.single.kind, SyncFaultKind.connection);
        expect(
          faults.single.error,
          isA<TransportClosedException>()
              .having((e) => e.code, 'code', code)
              .having((e) => e.reason, 'reason', reason),
        );
        expect(faults.single.stackTrace, isNotNull);
      });
    }
  });
}

/// The default transformer, keeping the server side of every upgraded socket.
class _RecordingTransformer extends DefaultWebSocketServerTransformer {
  final sockets = <WebSocket>[];

  @override
  Future<WebSocket> upgrade(HttpRequest request) async {
    final socket = await super.upgrade(request);
    sockets.add(socket);
    return socket;
  }
}

class _Todo {
  const _Todo({required this.text, this.isDone = false});

  factory _Todo.fromJson(Map<String, dynamic> json) {
    return _Todo(
      text: json['text'] as String,
      isDone: json['isDone'] as bool,
    );
  }

  final String text;
  final bool isDone;

  Map<String, dynamic> toJson() => {'text': text, 'isDone': isDone};

  @override
  String toString() {
    return 'Todo(text: $text, isDone: $isDone)';
  }

  @override
  bool operator ==(Object other) {
    if (other is _Todo) {
      return text == other.text && isDone == other.isDone;
    }
    return false;
  }

  @override
  int get hashCode => Object.hashAll([text, isDone]);
}
