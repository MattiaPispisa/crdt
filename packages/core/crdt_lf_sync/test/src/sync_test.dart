// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// ignore_for_file: avoid_redundant_argument_values - explicit test setup

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_lf_sync/central_server.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:test/test.dart';

import 'utils/awareness.dart';
import 'utils/in_memory_transport.dart';
import 'utils/scripted_connector.dart';
import 'utils/wait_until.dart';
import 'utils/wire.dart';

void main() {
  /// This test verifies that the client and server
  /// can communicate with each other
  /// and is used to validate the infrastructure before the next group.
  ///
  /// The next group assumes communication works
  /// and focuses solely on message exchange logic.
  group('Transport Integration Tests', () {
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

      final registry = InMemoryCRDTServerRegistry();

      final serverMessagesSent = <Message>[];
      final clientMessagesSent = <Message>[];

      void Function(List<int>) collect(List<Message> messages) {
        return (data) {
          final message = codec.decode(data);
          if (message != null) {
            messages.add(message);
          }
        };
      }

      final server = CentralSessionHost(serverRegistry: registry);

      await registry.addDocument(documentId);
      final registryDoc = (await registry.getDocument(documentId))!;
      CRDTListHandler<String>(
        registryDoc,
        'test-list',
        handlerType: 'test-list',
      );

      await server.start();

      final connector = InMemoryConnector(
        accept: server.acceptConnection,
        onLocalSend: collect(clientMessagesSent),
        onRemoteSend: collect(serverMessagesSent),
      );

      final clientDoc =
          CRDTDocument(peerId: clientPeerId, documentId: documentId);

      final client = TransportCentralClient(
        document: clientDoc,
        author: clientPeerId,
        connector: connector,
        messageCodec: codec,
      );

      expect(client.sessionId, isNull);

      final clientConnected = await client.connect();
      expect(clientConnected, isTrue);
      expect(client.sessionId, isNotNull);

      expect(
        connector.links,
        hasLength(1),
        reason: 'After connect, the client should have opened '
            'one connection to the server',
      );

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
      'Transport integration test -'
      ' already connected', () {
    // document
    const documentId = 'd77712cf-ec51-4448-bc2e-bd8e6d72d741';
    const todoList = 'todo-list';

    final codec = JsonMessageCodec<Message>(
      toJson: (message) => message.toJson(),
      fromJson: (json) =>
          CentralMessage.fromJson(json) ?? Message.fromJson(json),
    );

    // registry
    late InMemoryCRDTServerRegistry registry;

    // server
    late CentralSessionHost server;
    late List<Message> serverMessagesSent;
    late CRDTListHandler<Map<String, dynamic>> serverTodoListHandler;
    late _TestPluginServer testPluginServer;

    // clients
    late TransportCentralClient client1;
    late InMemoryConnector client1Connector;
    late List<Message> client1MessagesSent;
    late CRDTListHandler<Map<String, dynamic>> client1TodoListHandler;
    late _TestPluginClient testPluginClient1;

    late TransportCentralClient client2;
    late List<Message> client2MessagesSent;
    late CRDTListHandler<Map<String, dynamic>> client2TodoListHandler;
    late _TestPluginClient testPluginClient2;

    Future<void> waitForClient1Status(ConnectionStatus expectedStatus) {
      return client1.connectionStatus
          .firstWhere((status) => status == expectedStatus);
    }

    void Function(List<int>) collect(List<Message> messages) {
      return (data) {
        final message = codec.decode(data);
        if (message != null) {
          messages.add(message);
        }
      };
    }

    /// Setup a client and connect it to the server
    /// through an in-memory connection.
    ///
    /// Every [TransportCentralClient.connect] opens a new connection; the
    /// returned connector can make the server unreachable and reachable again.
    ///
    /// Returns a [_ClientSetup] with:
    /// - client: the TransportCentralClient instance
    /// - connector: the connector the client opens its connections with
    Future<_ClientSetup> setupClient({
      required PeerId peerId,
      required List<Message> messagesSent,
      required List<ClientSyncPlugin> clientPlugins,
    }) async {
      final connector = InMemoryConnector(
        accept: server.acceptConnection,
        onLocalSend: collect(messagesSent),
        onRemoteSend: collect(serverMessagesSent),
      );

      final clientDoc = CRDTDocument(
        peerId: peerId,
        documentId: documentId,
      );

      final client = TransportCentralClient(
        document: clientDoc,
        author: peerId,
        plugins: clientPlugins,
        connector: connector,
        messageCodec: codec,
      );

      final clientConnected = await client.connect();
      expect(clientConnected, isTrue);

      expect(
        connector.links,
        hasLength(1),
        reason: 'After connect, the client should have opened '
            'one connection to the server',
      );

      return _ClientSetup(client, connector);
    }

    List<_Todo> getTodoList(CRDTListHandler<Map<String, dynamic>> listHandler) {
      return listHandler.value.map(_Todo.fromJson).toList();
    }

    /// expect equals:
    /// - [client1TodoListHandler]
    /// - [client2TodoListHandler]
    /// - [serverTodoListHandler]
    ///
    /// if a list is provided it's also compered
    void expectSameList({List<_Todo>? list}) {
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
      if (list != null) {
        expect(
          getTodoList(client1TodoListHandler),
          orderedEquals(list),
          reason: 'client1 should have the same list as the provided list',
        );
      }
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

    group('should handle communication between clients', () {
      setUp(() async {
        serverMessagesSent = [];

        final client1PeerId = PeerId.generate();
        client1MessagesSent = [];

        final client2PeerId = PeerId.generate();
        client2MessagesSent = [];

        registry = InMemoryCRDTServerRegistry();

        testPluginServer = _TestPluginServer();
        server = CentralSessionHost(
          serverRegistry: registry,
          plugins: [
            testPluginServer,
          ],
        );

        await registry.addDocument(documentId);
        final registryDoc = (await registry.getDocument(documentId))!;
        serverTodoListHandler = CRDTListHandler(
          registryDoc,
          todoList,
          handlerType: todoList,
        );

        await server.start();

        testPluginClient1 = _TestPluginClient();
        final client1Setup = await setupClient(
          peerId: client1PeerId,
          messagesSent: client1MessagesSent,
          clientPlugins: [
            testPluginClient1,
          ],
        );
        client1 = client1Setup.client;
        client1Connector = client1Setup.connector;
        client1TodoListHandler = CRDTListHandler(
          client1.document,
          todoList,
          handlerType: todoList,
        );

        await Future<void>.delayed(Duration.zero);

        testPluginClient2 = _TestPluginClient();
        client2 = (await setupClient(
          peerId: client2PeerId,
          messagesSent: client2MessagesSent,
          clientPlugins: [
            testPluginClient2,
          ],
        ))
            .client;
        client2TodoListHandler = CRDTListHandler(
          client2.document,
          todoList,
          handlerType: todoList,
        );

        await Future<void>.delayed(Duration.zero);

        // await handshake messages to be exchanged
        // Verify handshake messages were exchanged
        final handshakeClient1Requests = client1MessagesSent
            .where((m) => m.type == CentralMessageType.handshakeRequest)
            .toList();
        final handshakeClient2Requests = client2MessagesSent
            .where((m) => m.type == CentralMessageType.handshakeRequest)
            .toList();
        final handshakeServerResponses = serverMessagesSent
            .where((m) => m.type == CentralMessageType.handshakeResponse)
            .toList();

        expect(handshakeClient1Requests.length, 1);
        expect(handshakeClient2Requests.length, 1);
        expect(handshakeServerResponses.length, 2);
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

      test(
        'should keep processing frames after an undecodable one '
        '(no buffer poisoning)',
        () async {
          // Feed client1 a malformed frame that cannot be decoded.
          // Regression: the client used to buffer this frame forever, so every
          // subsequent (valid) frame failed to decode.
          client1Connector.links.first.local.receive([0xff, 0xfe, 0x00, 0x01]);
          await Future<void>.delayed(Duration.zero);

          expect(client1.connectionStatusValue, ConnectionStatus.connected);

          // A valid change from client2 is broadcast to client1 through the
          // same channel that just carried the malformed frame.
          client2TodoListHandler.insert(
            0,
            const _Todo(text: 'Buy milk').toJson(),
          );
          await Future<void>.delayed(Duration.zero);

          // client1 still received and applied the valid change.
          expectSameList(list: const [_Todo(text: 'Buy milk')]);
        },
      );

      test('should be synced server and clients after a snapshot', () async {
        client1TodoListHandler
          ..insert(0, const _Todo(text: 'Buy milk').toJson())
          ..insert(1, const _Todo(text: 'Buy apples').toJson());

        await Future<void>.delayed(Duration.zero);

        client2TodoListHandler
          ..insert(2, const _Todo(text: 'Buy cheese').toJson())
          ..insert(3, const _Todo(text: 'Buy bread').toJson());

        await Future<void>.delayed(Duration.zero);

        expectSameList();

        final snap = await registry.createSnapshot(documentId);
        final doc = (await registry.getDocument(documentId))!;
        final changes = doc.exportChanges();

        await server.broadcastMessage(
          CentralMessage.documentStatus(
            documentId: documentId,
            snapshot: snap,
            changes: changes,
            versionVector: doc.getVersionVector(),
          ),
        );

        await Future<void>.delayed(Duration.zero);

        expectSameList();
        expectSameChanges(0);
      });

      test('should handshake when sync problems occurs', () async {
        client1Connector.links.first.breakLink();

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

      test('should send changes when sync problems occurs', () async {
        // add error to client1 connection
        client1Connector.links.first.breakLink();

        await waitForClient1Status(ConnectionStatus.reconnecting);

        // client1 makes changes during sync problems
        // (none is sent to the server)
        client1TodoListHandler
          ..insert(0, const _Todo(text: 'Buy milk').toJson())
          ..insert(1, const _Todo(text: 'Buy apples').toJson());

        var client1Changes = client1MessagesSent
            .where((m) => m.type == CentralMessageType.change)
            .toList();
        var serverChanges = serverMessagesSent
            .where((m) => m.type == CentralMessageType.change)
            .toList();

        expect(
          client1MessagesSent,
          orderedEquals([isA<HandshakeRequestMessage>()]),
          reason: 'client1 should not send changes when sync problems occurs',
        );
        expect(serverChanges.length, 0);

        await waitForClient1Status(ConnectionStatus.connected);

        // wait client 1 messages after reconnection
        await Future<void>.delayed(Duration.zero);

        // After reconnection, changes should be sent
        client1Changes = client1MessagesSent
            .where((m) => m.type == CentralMessageType.changes)
            .toList();

        expect(
          client1Changes.length,
          1,
          reason: 'after sync problems the client send the changes'
              ' not available on the server',
        );
        serverChanges = serverMessagesSent
            .where((m) => m.type == CentralMessageType.change)
            .toList();
        expect(serverChanges.length, 2);

        expectSameList(
          list: const [
            _Todo(text: 'Buy milk'),
            _Todo(text: 'Buy apples'),
          ],
        );
      });

      test(
          'should align clients - '
          'client1 after sync problems should import client2 changes',
          () async {
        // add error to client1 connection
        client1Connector.links.first.breakLink();

        await waitForClient1Status(ConnectionStatus.reconnecting);

        client1TodoListHandler
          ..insert(0, const _Todo(text: 'Buy milk').toJson())
          ..insert(1, const _Todo(text: 'Buy apples').toJson());

        await waitForClient1Status(ConnectionStatus.connected);

        await Future<void>.delayed(Duration.zero);

        expectSameList(
          list: const [
            _Todo(text: 'Buy milk'),
            _Todo(text: 'Buy apples'),
          ],
        );
      });

      test(
          'should align clients - '
          'client1 after sync problems should import client2 changes '
          'and send it unsent changes to the server', () async {
        // add error to client1 connection
        client1Connector.links.first.breakLink();

        await waitForClient1Status(ConnectionStatus.reconnecting);

        // client1 makes changes during sync problems
        // (none is sent to the server)
        client1TodoListHandler
          ..insert(0, const _Todo(text: 'Buy milk').toJson())
          ..insert(1, const _Todo(text: 'Buy apples').toJson());

        // client2 make changes and sent them to the server
        client2TodoListHandler
          ..insert(0, const _Todo(text: 'Buy bread').toJson())
          ..insert(1, const _Todo(text: 'Buy cheese').toJson());

        await waitForClient1Status(ConnectionStatus.connected);

        await Future<void>.delayed(Duration.zero);

        expectSameList();
      });

      test(
          'should align clients -'
          ' client1 after sync occurs must align also with a server snapshot',
          () async {
        // add error to client1 connection
        client1Connector.links.first.breakLink();

        await waitForClient1Status(ConnectionStatus.reconnecting);

        // client1 makes changes during sync problems
        // (none is sent to the server)
        client1TodoListHandler
          ..insert(0, const _Todo(text: 'Buy milk').toJson())
          ..insert(1, const _Todo(text: 'Buy apples').toJson());

        // client2 make changes and sent them to the server
        client2TodoListHandler
          ..insert(0, const _Todo(text: 'Buy bread').toJson())
          ..insert(1, const _Todo(text: 'Buy cheese').toJson());

        await Future<void>.delayed(Duration.zero);

        // ensure server has client2 changes
        expect(
          getTodoList(serverTodoListHandler),
          orderedEquals(const [
            _Todo(text: 'Buy bread'),
            _Todo(text: 'Buy cheese'),
          ]),
        );

        // create a server snapshot and broadcast it to clients
        final snapshot = await registry.createSnapshot(documentId);
        final document = (await registry.getDocument(documentId))!;
        final changes = document.exportChanges();

        await server.broadcastMessage(
          CentralMessage.documentStatus(
            documentId: documentId,
            versionVector: document.getVersionVector(),
            changes: changes,
            snapshot: snapshot,
          ),
        );

        await Future<void>.delayed(Duration.zero);

        // ensure status correctness
        expect(
          serverMessagesSent,
          contains(
            isA<DocumentStatusMessage>()
                .having((d) => d.changes?.length, 'length', 0)
                .having(
                  (d) => d.snapshot,
                  'snapshot',
                  isA<Snapshot>(),
                ),
          ),
        );

        // with snapshot client2 prune its changes
        expect(
          client2.document.exportChanges().length,
          0,
        );
        // client1 has sync problems,
        // so it has its changes not available on the server
        expect(
          client1.document.exportChanges().length,
          2,
        );

        await waitForClient1Status(ConnectionStatus.connected);

        await Future<void>.delayed(Duration.zero);

        expect(
          getTodoList(client1TodoListHandler),
          containsAll(const [
            _Todo(text: 'Buy milk'),
            _Todo(text: 'Buy apples'),
            _Todo(text: 'Buy bread'),
            _Todo(text: 'Buy cheese'),
          ]),
        );
        expectSameList();

        // client1 changes received from server after the snapshot
        expect(client2.document.exportChanges().length, 2);
        expect(client1.document.exportChanges().length, 2);
      });

      test('should handle explicit client disconnection', () async {
        expect(client1.connectionStatusValue, ConnectionStatus.connected);
        expect(client1.sessionId, isNotNull);

        // Explicitly disconnect the client
        unawaited(client1.disconnect());

        await waitForClient1Status(ConnectionStatus.disconnected);

        expect(client1.connectionStatusValue, ConnectionStatus.disconnected);
        expect(client1.sessionId, isNull);
      });

      test(
        'should handle simulated disconnection and reconnect with new session',
        () async {
          // Use client1 which already has dynamic transport factory
          // Store initial session ID
          final initialSessionId = client1.sessionId!;
          expect(initialSessionId, isNotNull);
          expect(client1.connectionStatusValue, ConnectionStatus.connected);

          // Simulate a permanent client1 disconnection
          unawaited(client1Connector.goOffline());

          // Wait for the client to detect disconnection and try to reconnect
          await Future<void>.delayed(Duration.zero);

          // Wait for error state after reconnection attempts fail
          // This may take several seconds (5 attempts * 1 second interval)
          await waitForClient1Status(ConnectionStatus.error);

          expect(client1.connectionStatusValue, ConnectionStatus.error);

          // Make the server reachable again for the reconnection
          final linkCountBefore = client1Connector.links.length;
          client1Connector.reachable = true;

          expect(
            serverMessagesSent,
            isNot(contains(isA<DocumentStatusMessage>())),
          );

          // Client1 reconnects - this will call transportFactory again
          // which will now open a new connection
          final reconnected = await client1.connect();
          expect(reconnected, isTrue);

          // Verify that a new connection was opened to the server
          expect(
            client1Connector.links.length,
            linkCountBefore + 1,
            reason: 'A new connection should be created for the reconnection',
          );

          // Verify new session was created
          expect(client1.connectionStatusValue, ConnectionStatus.connected);
          expect(client1.sessionId, isNotNull);
          expect(
            client1.sessionId,
            isNot(equals(initialSessionId)),
            reason: 'A new sessionId should be assigned after reconnection',
          );

          await Future<void>.delayed(Duration.zero);
          expect(
            serverMessagesSent,
            isNot(contains(isA<DocumentStatusMessage>())),
            reason: 'No reason to request a document status after reconnection',
          );
        },
      );

      test('should client1 from error state to connected', () async {
        unawaited(client1Connector.goOffline());
        await Future<void>.delayed(Duration.zero);
        await waitForClient1Status(ConnectionStatus.error);
        // now client1 should be in error

        client2TodoListHandler
          ..insert(
            0,
            const _Todo(text: 'Buy bread').toJson(),
          )
          ..insert(
            1,
            const _Todo(text: 'Buy milk').toJson(),
          );

        await Future<void>.delayed(Duration.zero);

        var serverDoc = (await registry.getDocument(documentId))!;

        // server is sync with client2, client1 is in error
        expect(client1.document.exportChanges().length, 0);
        expect(client2.document.exportChanges().length, 2);
        expect(serverDoc.exportChanges().length, 2);

        // client1 makes changes during sync problems
        // (none is sent to the server)
        client1TodoListHandler.insert(
          0,
          const _Todo(text: 'Buy cheese').toJson(),
        );

        await Future<void>.delayed(Duration.zero);

        expect(client1.document.exportChanges().length, 1);
        expect(client2.document.exportChanges().length, 2);
        expect(serverDoc.exportChanges().length, 2);

        // take a snapshot of the server and broadcast it to clients
        final snap = await registry.createSnapshot(documentId);
        serverDoc = (await registry.getDocument(documentId))!;

        await server.broadcastMessage(
          CentralMessage.documentStatus(
            documentId: documentId,
            snapshot: snap,
            changes: serverDoc.exportChanges(),
            versionVector: serverDoc.getVersionVector(),
          ),
        );

        await Future<void>.delayed(Duration.zero);

        expect(client1.document.exportChanges().length, 1);
        expect(client2.document.exportChanges().length, 0);
        expect(serverDoc.exportChanges().length, 0);

        // reconnect client1
        client1Connector.reachable = true;
        unawaited(client1.connect());
        await waitForClient1Status(ConnectionStatus.connected);

        await Future<void>.delayed(Duration.zero);

        // now client1 should be sync with server and client2
        expect(client1.document.exportChanges().length, 1);
        expect(client2.document.exportChanges().length, 1);
        expect(serverDoc.exportChanges().length, 1);
        expectSameList();
      });

      test('should send message to client', () async {
        final clientId = client1.sessionId!;
        final timestamp = DateTime(1997, 11, 12).millisecondsSinceEpoch;

        final initialPongCount =
            serverMessagesSent.where((m) => m.type == MessageType.pong).length;

        await server.sendMessageToClient(
          clientId,
          Message.pong(
            documentId: documentId,
            originalTimestamp: timestamp,
            responseTimestamp: timestamp,
          ),
        );

        await Future<void>.delayed(Duration.zero);

        final pongCount =
            serverMessagesSent.where((m) => m.type == MessageType.pong).length;
        expect(pongCount, initialPongCount + 1);
      });

      group('plugins system', () {
        test('should setup plugins correctly', () {
          expect(testPluginServer.sessionDocumentRegisteredCount, 2);
          expect(testPluginServer.sessionNewSessionCount, 2);

          expect(testPluginClient1.connectedCount, 1);
          expect(testPluginClient2.connectedCount, 1);

          expect(testPluginServer.sessionMessageCount, 0);
          expect(testPluginClient1.messageCount, 0);
          expect(testPluginClient2.messageCount, 0);
        });

        test('should communicate with plugins', () async {
          await testPluginServer.sendCount(documentId);

          await Future<void>.delayed(Duration.zero);

          expect(testPluginClient1.count, equals(1));
          expect(testPluginClient2.count, equals(1));

          await testPluginClient1.sendCount();

          await Future<void>.delayed(Duration.zero);

          expect(testPluginServer.count, equals(2));
        });

        test('should dispose plugins correctly', () async {
          await client1.disconnect();
          await client2.disconnect();
          client1.dispose();
          client2.dispose();

          await server.dispose();

          expect(testPluginServer.disposeCount, equals(1));
          expect(testPluginClient1.disposeCount, equals(1));
          expect(testPluginClient2.disposeCount, equals(1));
        });
      });
    });

    group('awareness plugin', () {
      late ClientAwarenessPlugin client1AwarenessPlugin;
      late ClientAwarenessPlugin client2AwarenessPlugin;
      late ServerAwarenessPlugin serverAwarenessPlugin;

      setUp(() async {
        serverMessagesSent = [];

        final client1PeerId = PeerId.generate();
        client1MessagesSent = [];

        final client2PeerId = PeerId.generate();
        client2MessagesSent = [];

        registry = InMemoryCRDTServerRegistry();

        serverAwarenessPlugin = ServerAwarenessPlugin();
        server = CentralSessionHost(
          serverRegistry: registry,
          plugins: [
            serverAwarenessPlugin,
          ],
        );

        await registry.addDocument(documentId);
        final registryDoc = (await registry.getDocument(documentId))!;
        serverTodoListHandler = CRDTListHandler(
          registryDoc,
          todoList,
          handlerType: todoList,
        );

        await server.start();

        client1AwarenessPlugin = ClientAwarenessPlugin(
          throttleDuration: const Duration(milliseconds: 10),
        );
        client1 = (await setupClient(
          peerId: client1PeerId,
          messagesSent: client1MessagesSent,
          clientPlugins: [
            client1AwarenessPlugin,
          ],
        ))
            .client;

        client1TodoListHandler = CRDTListHandler(
          client1.document,
          todoList,
          handlerType: todoList,
        );

        await Future<void>.delayed(Duration.zero);

        client2AwarenessPlugin = ClientAwarenessPlugin(
          throttleDuration: const Duration(milliseconds: 10),
        );
        client2 = (await setupClient(
          peerId: client2PeerId,
          messagesSent: client2MessagesSent,
          clientPlugins: [
            client2AwarenessPlugin,
          ],
        ))
            .client;
        client2TodoListHandler = CRDTListHandler(
          client2.document,
          todoList,
          handlerType: todoList,
        );

        await Future<void>.delayed(Duration.zero);
      });

      test('should communicate correctly', () async {
        // update client awareness
        client1AwarenessPlugin.updateLocalState({
          'positionX': 0,
          'positionY': 0,
        });
        await Future<void>.delayed(Duration.zero);

        final client1Id = client1.sessionId!;
        final client2Id = client2.sessionId!;

        var client1Awareness = ClientAwareness(
          clientId: client1Id,
          metadata: {
            'positionX': 0,
            'positionY': 0,
          },
        );
        expect(
          client1AwarenessPlugin.awareness.states[client1Id],
          ClientAwarenessMatcher(clientAwareness: client1Awareness),
        );
        expect(
          client2AwarenessPlugin.awareness.states[client1Id],
          ClientAwarenessMatcher(clientAwareness: client1Awareness),
        );

        expect(
          client1AwarenessPlugin.myState,
          ClientAwarenessMatcher(clientAwareness: client1Awareness),
        );
        expect(
          client2AwarenessPlugin.myState,
          ClientAwarenessMatcher(
            clientAwareness: ClientAwareness(
              clientId: client2Id,
              metadata: {},
            ),
          ),
        );

        // wait throttle duration
        await Future<void>.delayed(const Duration(milliseconds: 20));

        client1AwarenessPlugin.requestState(documentId);

        // wait throttle duration
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // update clients awareness after client1 throttle duration
        client2AwarenessPlugin.updateLocalState({
          'positionX': 1,
          'positionY': 1,
        });

        client1AwarenessPlugin.updateLocalState({
          'positionX': 10,
          'positionY': 10,
        });

        // wait throttle duration
        await Future<void>.delayed(const Duration(milliseconds: 20));

        client1Awareness = ClientAwareness(
          clientId: client1Id,
          metadata: {
            'positionX': 10,
            'positionY': 10,
          },
        );
        final client2Awareness = ClientAwareness(
          clientId: client2Id,
          metadata: {
            'positionX': 1,
            'positionY': 1,
          },
        );

        expect(
          client1AwarenessPlugin.myState,
          ClientAwarenessMatcher(
            clientAwareness: client1Awareness,
          ),
        );
        expect(
          client2AwarenessPlugin.myState,
          ClientAwarenessMatcher(clientAwareness: client2Awareness),
        );

        await Future<void>.delayed(Duration.zero);

        expect(
          client1AwarenessPlugin.awareness,
          DocumentAwarenessMatcher(
            documentAwareness: DocumentAwareness(
              documentId: documentId,
              states: {
                client1Id: client1Awareness,
                client2Id: client2Awareness,
              },
            ),
          ),
        );

        expect(
          client2AwarenessPlugin.awareness,
          DocumentAwarenessMatcher(
            documentAwareness: DocumentAwareness(
              documentId: documentId,
              states: {
                client1Id: client1Awareness,
                client2Id: client2Awareness,
              },
            ),
          ),
        );

        expect(
          () => client1AwarenessPlugin.dispose(),
          returnsNormally,
        );
        expect(
          () => serverAwarenessPlugin.dispose(),
          returnsNormally,
        );
      });
    });
  });

  group('Large messages', () {
    const documentId = 'large-messages';
    const textId = 'content';

    // A server from before fragments: it neither declares nor reads the field.
    final oldServerCodec = JsonMessageCodec<Message>(
      toJson: (message) => message.toJson()..remove('acceptsFragments'),
      fromJson: (json) {
        json.remove('acceptsFragments');
        return CentralMessage.fromJson(json) ?? Message.fromJson(json);
      },
    );

    late CentralSessionHost server;
    late List<TransportCentralClient> clients;
    late Map<TransportCentralClient, CRDTFugueTextHandler> texts;
    late Map<TransportCentralClient, InMemoryConnector> connectors;

    tearDown(() async {
      for (final client in clients) {
        client.dispose();
      }
      await server.dispose();
    });

    Future<void> startServer({
      int? maxBufferSize,
      int? maxFrameSize,
      int? maxMessageSize,
      MessageCodec<Message>? messageCodec,
    }) async {
      clients = [];
      texts = {};
      connectors = {};
      final registry = InMemoryCRDTServerRegistry();
      await registry.addDocument(documentId);
      CRDTFugueTextHandler((await registry.getDocument(documentId))!, textId);
      server = CentralSessionHost(
        serverRegistry: registry,
        maxBufferSize: maxBufferSize,
        maxFrameSize: maxFrameSize,
        maxMessageSize: maxMessageSize,
        messageCodec: messageCodec,
      );
      await server.start();
    }

    Future<TransportCentralClient> connectClient({
      List<List<int>>? sent,
      List<List<int>>? received,
      int? maxBufferSize,
      int? maxFrameSize,
      int? maxMessageSize,
      Duration? sendDelay,
      int? uploadBandwidth,
      Duration? pingInterval,
      Duration? pingTimeout,
      bool connects = true,
    }) async {
      final document = CRDTDocument(documentId: documentId);
      final text = CRDTFugueTextHandler(document, textId);
      final connector = InMemoryConnector(
        accept: server.acceptConnection,
        onLocalSend: sent?.add,
        onRemoteSend: received?.add,
        sendDelay: sendDelay,
        uploadBandwidth: uploadBandwidth,
      );
      final client = TransportCentralClient(
        document: document,
        author: document.peerId,
        connector: connector,
        maxBufferSize: maxBufferSize,
        maxFrameSize: maxFrameSize,
        maxMessageSize: maxMessageSize,
        pingInterval: pingInterval,
        pingTimeout: pingTimeout,
      );
      clients.add(client);
      texts[client] = text;
      connectors[client] = connector;
      expect(await client.connect(), connects);
      return client;
    }

    String textOf(TransportCentralClient client) => texts[client]!.value;

    void insert(TransportCentralClient client, String text) =>
        texts[client]!.insert(0, text);

    /// Polls [condition], which waits for a timer, in real time.
    Future<void> waitInRealTime(bool Function() condition) async {
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          fail('condition not met within 5 s');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    test(
        'a message larger than maxBufferSize arrives, both ways and from a '
        'late joiner', () async {
      const limits = (buffer: 8 * 1024, frame: 2048);
      await startServer(
        maxBufferSize: limits.buffer,
        maxFrameSize: limits.frame,
      );
      final sent = <List<int>>[];
      final received = <List<int>>[];
      final writer = await connectClient(
        sent: sent,
        maxBufferSize: limits.buffer,
        maxFrameSize: limits.frame,
      );
      final reader = await connectClient(
        received: received,
        maxBufferSize: limits.buffer,
        maxFrameSize: limits.frame,
      );

      final text = 'x' * 5000;
      insert(writer, text);
      await waitUntil(
        () => textOf(reader) == text,
        reason: 'the reader gets the text',
      );

      expect(sent.fragments, isNotEmpty);
      expect(received.fragments, isNotEmpty);

      // A late joiner gets the whole document in a fragmented handshake, and
      // then fragments its own large messages.
      final lateSent = <List<int>>[];
      final late = await connectClient(
        sent: lateSent,
        maxBufferSize: limits.buffer,
        maxFrameSize: limits.frame,
      );
      expect(textOf(late), text);

      final lateText = 'y' * 5000;
      insert(late, lateText);
      await waitUntil(
        () => textOf(reader) == lateText + text,
        reason: 'the reader gets the text of the late joiner',
      );

      expect(lateSent.fragments, isNotEmpty);
      // One handshake: the large change needed no reconnect.
      expect(
        lateSent.messages(wireCodec).whereType<HandshakeRequestMessage>(),
        hasLength(1),
      );
    });

    test('a server that does not declare fragments gets whole frames',
        () async {
      await startServer(messageCodec: oldServerCodec);
      final sent = <List<int>>[];
      final received = <List<int>>[];
      final writer = await connectClient(sent: sent, maxFrameSize: 2048);
      final reader = await connectClient(received: received);

      final text = 'x' * 5000;
      insert(writer, text);
      await waitUntil(
        () => textOf(reader) == text,
        reason: 'the reader gets the text',
      );

      expect(sent.fragments, isEmpty);
      expect(sent.messages(wireCodec).whereType<ChangeMessage>(), hasLength(1));
      expect(received.fragments, isEmpty);
    });

    test('a ping goes between the fragments of a large message', () async {
      await startServer();
      final sent = <List<int>>[];
      final writer = await connectClient(
        sent: sent,
        maxFrameSize: FrameFragmenter.minFrameSize,
        sendDelay: const Duration(milliseconds: 2),
        pingInterval: const Duration(milliseconds: 10),
      );
      final reader = await connectClient();

      final text = 'x' * 2000;
      insert(writer, text);
      await waitInRealTime(() => textOf(reader) == text);

      expect(
        sent.duringFragments.messages(wireCodec).whereType<PingMessage>(),
        isNotEmpty,
      );
      expect(writer.connectionStatusValue, ConnectionStatus.connected);
    });

    test('a long upload on a buffering transport keeps the connection',
        () async {
      await startServer();
      final writer = await connectClient(
        // About one second for the change below.
        uploadBandwidth: 256 * 1024,
        pingInterval: const Duration(milliseconds: 20),
        pingTimeout: const Duration(milliseconds: 300),
      );
      final reader = await connectClient();
      final statuses = <ConnectionStatus>[];
      writer.connectionStatus.listen(statuses.add);

      final text = 'x' * 10000;
      insert(writer, text);
      await waitInRealTime(() => textOf(reader) == text);

      expect(statuses, isNot(contains(ConnectionStatus.reconnecting)));
      expect(connectors[writer]!.links, hasLength(1));
    });

    test('a message over the server maxMessageSize is refused with a fault',
        () async {
      await startServer(maxMessageSize: 4096);
      final writer = await connectClient();
      final faults = <SyncFault>[];
      writer.faults.listen(faults.add);

      insert(writer, 'x' * 5000);
      await waitUntil(
        () => faults.isNotEmpty,
        reason: 'the writer reports the refusal',
      );

      expect(
        faults.single.error,
        isA<ErrorMessage>().having(
          (e) => e.code,
          'code',
          Protocol.errorMessageTooLarge,
        ),
      );
      expect(writer.connectionStatusValue, ConnectionStatus.connected);
    });

    test('a fragmented message over maxMessageSize is dropped with a fault',
        () async {
      await startServer();
      final writer = await connectClient();
      final reader = await connectClient(maxMessageSize: 4096);
      final faults = <SyncFault>[];
      reader.faults.listen(faults.add);

      insert(writer, 'x' * 5000);
      await waitUntil(
        () => faults.isNotEmpty,
        reason: 'the reader reports the dropped message',
      );

      expect(
        faults.single.error,
        isA<FragmentReassemblyException>().having(
          (e) => e.message,
          'message',
          contains('larger than 4096 bytes'),
        ),
      );
      expect(textOf(reader), isEmpty);
      expect(reader.connectionStatusValue, ConnectionStatus.connected);
    });

    test('a handshake response over the client maxMessageSize stops it',
        () async {
      await startServer(maxFrameSize: 2048);
      final writer = await connectClient();
      final reader = await connectClient();
      insert(writer, 'x' * 5000);
      await waitUntil(
        () => textOf(reader).isNotEmpty,
        reason: 'the reader gets the text',
      );

      final late = await connectClient(maxMessageSize: 4096, connects: false);

      expect(late.connectionStatusValue, ConnectionStatus.error);
      expect(late.lastFault!.reason, contains('maxMessageSize'));
      expect(late.lastFault!.error, isA<FragmentReassemblyException>());
      await waitUntil(
        () => !connectors[late]!.lastLink.local.isConnected,
        reason: 'the client closes its connection',
      );
      expect(connectors[late]!.links, hasLength(1));
    });
  });
}

enum _TestPluginMessageType implements MessageTypeValue {
  testPluginMessage(100);

  const _TestPluginMessageType(this.value);

  @override
  final int value;
}

class _TestPluginClient extends ClientSyncPlugin {
  _TestPluginClient()
      : messageCodec = JsonMessageCodec<Message>(
          toJson: (message) => message.toJson(),
          fromJson: _TestPluginMessage.fromJson,
        );

  int disposeCount = 0;
  int connectedCount = 0;
  int disconnectedCount = 0;
  int messageCount = 0;

  int count = 0;

  @override
  void dispose() {
    disposeCount++;
    return;
  }

  Future<void> sendCount() async {
    await client.sendMessage(
      _TestPluginMessage(
        client.document.documentId,
        count: count + 1,
      ),
    );
  }

  @override
  final MessageCodec<Message> messageCodec;

  @override
  String get name => 'test-plugin';

  @override
  void onConnected() {
    connectedCount++;
    return;
  }

  @override
  void onDisconnected() {
    disconnectedCount++;
    return;
  }

  @override
  void onMessage(Message message) {
    if (message is _TestPluginMessage) {
      messageCount++;
      count = message.count;
    }

    return;
  }
}

class _TestPluginServer extends ServerSyncPlugin {
  _TestPluginServer()
      : messageCodec = JsonMessageCodec<Message>(
          toJson: (message) => message.toJson(),
          fromJson: _TestPluginMessage.fromJson,
        );

  int sessionClosedCount = 0;
  int sessionMessageCount = 0;
  int sessionNewSessionCount = 0;
  int sessionDocumentRegisteredCount = 0;
  int disposeCount = 0;

  int count = 0;

  @override
  void dispose() {
    disposeCount++;
    return;
  }

  @override
  final MessageCodec<Message> messageCodec;

  @override
  String get name => 'test-plugin';

  @override
  void onDocumentRegistered(ClientSession session, String documentId) {
    sessionDocumentRegisteredCount++;
  }

  Future<void> sendCount(String documentId) async {
    await server.broadcastMessage(
      _TestPluginMessage(
        documentId,
        count: count + 1,
      ),
    );
  }

  @override
  void onMessage(ClientSession session, Message message) {
    if (message is _TestPluginMessage) {
      sessionMessageCount++;
      count = message.count;
    }

    return;
  }

  @override
  void onNewSession(ClientSession session) {
    sessionNewSessionCount++;
    return;
  }

  @override
  void onSessionClosed(ClientSession session) {
    sessionClosedCount++;
    return;
  }
}

class _TestPluginMessage extends Message {
  const _TestPluginMessage(
    String documentId, {
    required this.count,
  }) : super(
          _TestPluginMessageType.testPluginMessage,
          documentId,
        );

  factory _TestPluginMessage.fromJson(Map<String, dynamic> json) {
    return _TestPluginMessage(
      json['documentId'] as String,
      count: json['count'] as int,
    );
  }

  final int count;

  @override
  Map<String, dynamic> toJson() {
    return {
      'type': type.value,
      'documentId': documentId,
      'count': count,
    };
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

  _Todo copyWith({String? text, bool? isDone}) {
    return _Todo(
      text: text ?? this.text,
      isDone: isDone ?? this.isDone,
    );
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

/// Helper class to hold a client and its connector
class _ClientSetup {
  _ClientSetup(this.client, this.connector);

  final TransportCentralClient client;
  final InMemoryConnector connector;
}
