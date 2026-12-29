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
import 'utils/fake_time.dart';
import 'utils/in_memory_transport.dart';
import 'utils/scripted_connector.dart';
import 'utils/wait_until.dart';
import 'utils/wire.dart';

void main() {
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
    late List<ServerSyncPlugin> serverPlugins;

    // clients
    late TransportCentralClient client1;
    late InMemoryConnector client1Connector;
    late List<Message> client1MessagesSent;
    late List<Message> client1MessagesReceived;
    late CRDTListHandler<Map<String, dynamic>> client1TodoListHandler;
    late List<ClientSyncPlugin> client1Plugins;

    late TransportCentralClient client2;
    late List<Message> client2MessagesSent;
    late List<Message> client2MessagesReceived;
    late CRDTListHandler<Map<String, dynamic>> client2TodoListHandler;
    late List<ClientSyncPlugin> client2Plugins;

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
      required List<Message> messagesReceived,
      required List<ClientSyncPlugin> clientPlugins,
    }) async {
      final collectReceived = collect(messagesReceived);
      final collectFromServer = collect(serverMessagesSent);
      final connector = InMemoryConnector(
        accept: server.acceptConnection,
        onLocalSend: collect(messagesSent),
        onRemoteSend: (data) {
          collectReceived(data);
          collectFromServer(data);
        },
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

    /// Starts the server, then connects both clients.
    Future<void> openRoom() async {
      serverMessagesSent = [];
      client1MessagesSent = [];
      client1MessagesReceived = [];
      client2MessagesSent = [];
      client2MessagesReceived = [];

      registry = InMemoryCRDTServerRegistry();
      server = CentralSessionHost(
        serverRegistry: registry,
        plugins: serverPlugins,
      );

      await registry.addDocument(documentId);
      final registryDoc = (await registry.getDocument(documentId))!;
      serverTodoListHandler = CRDTListHandler(
        registryDoc,
        todoList,
        handlerType: todoList,
      );

      await server.start();

      final client1Setup = await setupClient(
        peerId: PeerId.generate(),
        messagesSent: client1MessagesSent,
        messagesReceived: client1MessagesReceived,
        clientPlugins: client1Plugins,
      );
      client1 = client1Setup.client;
      client1Connector = client1Setup.connector;
      client1TodoListHandler = CRDTListHandler(
        client1.document,
        todoList,
        handlerType: todoList,
      );

      client2 = (await setupClient(
        peerId: PeerId.generate(),
        messagesSent: client2MessagesSent,
        messagesReceived: client2MessagesReceived,
        clientPlugins: client2Plugins,
      ))
          .client;
      client2TodoListHandler = CRDTListHandler(
        client2.document,
        todoList,
        handlerType: todoList,
      );

      for (final sent in [client1MessagesSent, client2MessagesSent]) {
        expect(sent, [isA<HandshakeRequestMessage>()]);
      }
      for (final received in [
        client1MessagesReceived,
        client2MessagesReceived,
      ]) {
        expect(received.whereType<HandshakeResponseMessage>(), hasLength(1));
      }
    }

    /// A test that runs in simulated time, on a server with two connected
    /// clients.
    void roomTest(
      String description,
      Future<void> Function(FakeTime time) body,
    ) {
      test(description, () {
        return fakeTime((time) async {
          await time.complete(openRoom);

          await body(time);

          await time.complete(() async {
            client1.dispose();
            client2.dispose();
            await server.stop();
            await registry.clear();
          });
        });
      });
    }

    /// Breaks the connection of client1, which waits to reconnect.
    Future<void> breakClient1(FakeTime time) async {
      client1Connector.links.first.breakLink();
      await time.flush();
      expect(client1.connectionStatusValue, ConnectionStatus.reconnecting);
    }

    Future<void> reconnectClient1(FakeTime time) async {
      await time.elapse(CentralProtocol.reconnectInterval);
      expect(client1.connectionStatusValue, ConnectionStatus.connected);
    }

    /// Makes the server unreachable for client1 until it gives up.
    Future<void> loseClient1(FakeTime time) async {
      unawaited(client1Connector.goOffline());
      await time.elapse(const Duration(minutes: 1));
      expect(client1.connectionStatusValue, ConnectionStatus.error);
    }

    group('should handle communication between clients', () {
      late _TestPluginServer testPluginServer;
      late _TestPluginClient testPluginClient1;
      late _TestPluginClient testPluginClient2;

      setUp(() {
        serverPlugins = [testPluginServer = _TestPluginServer()];
        client1Plugins = [testPluginClient1 = _TestPluginClient()];
        client2Plugins = [testPluginClient2 = _TestPluginClient()];
      });

      roomTest('should handle communication between clients', (time) async {
        client1TodoListHandler.insert(
          0,
          const _Todo(text: 'Buy milk').toJson(),
        );
        await time.flush();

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

      roomTest(
        'should keep processing frames after an undecodable one '
        '(no buffer poisoning)',
        (time) async {
          // Feed client1 a malformed frame that cannot be decoded.
          // Regression: the client used to buffer this frame forever, so every
          // subsequent (valid) frame failed to decode.
          client1Connector.links.first.local.receive([0xff, 0xfe, 0x00, 0x01]);
          await time.flush();

          expect(client1.connectionStatusValue, ConnectionStatus.connected);

          // A valid change from client2 is broadcast to client1 through the
          // same channel that just carried the malformed frame.
          client2TodoListHandler.insert(
            0,
            const _Todo(text: 'Buy milk').toJson(),
          );
          await time.flush();

          // client1 still received and applied the valid change.
          expectSameList(list: const [_Todo(text: 'Buy milk')]);
        },
      );

      roomTest('should be synced server and clients after a snapshot',
          (time) async {
        client1TodoListHandler
          ..insert(0, const _Todo(text: 'Buy milk').toJson())
          ..insert(1, const _Todo(text: 'Buy apples').toJson());

        await time.flush();

        client2TodoListHandler
          ..insert(2, const _Todo(text: 'Buy cheese').toJson())
          ..insert(3, const _Todo(text: 'Buy bread').toJson());

        await time.flush();

        expectSameList();

        final snap = await registry.createSnapshot(documentId);
        final doc = (await registry.getDocument(documentId))!;
        final changes = doc.exportChanges();

        await time.complete(
          () => server.broadcastMessage(
            CentralMessage.documentStatus(
              documentId: documentId,
              snapshot: snap,
              changes: changes,
              versionVector: doc.getVersionVector(),
            ),
          ),
        );

        await time.flush();

        expectSameList();
        expectSameChanges(0);
      });

      roomTest('should send changes when sync problems occurs', (time) async {
        await breakClient1(time);

        // client1 makes changes during sync problems
        // (none is sent to the server)
        client1TodoListHandler
          ..insert(0, const _Todo(text: 'Buy milk').toJson())
          ..insert(1, const _Todo(text: 'Buy apples').toJson());

        var serverChanges = serverMessagesSent
            .where((m) => m.type == CentralMessageType.change)
            .toList();

        expect(
          client1MessagesSent,
          orderedEquals([isA<HandshakeRequestMessage>()]),
          reason: 'client1 should not send changes when sync problems occurs',
        );
        expect(serverChanges.length, 0);

        await reconnectClient1(time);

        // client1 opened a new session, with a handshake of its own
        expect(
          client1MessagesSent.whereType<HandshakeRequestMessage>(),
          hasLength(2),
        );
        expect(
          client1MessagesReceived.whereType<HandshakeResponseMessage>(),
          hasLength(2),
        );
        expect(
          client2MessagesReceived.whereType<HandshakeResponseMessage>(),
          hasLength(1),
        );

        // After reconnection, changes should be sent
        final client1Changes = client1MessagesSent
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

      roomTest(
          'should align clients - '
          'client1 after sync problems should import client2 changes '
          'and send it unsent changes to the server', (time) async {
        await breakClient1(time);

        // client1 makes changes during sync problems
        // (none is sent to the server)
        client1TodoListHandler
          ..insert(0, const _Todo(text: 'Buy milk').toJson())
          ..insert(1, const _Todo(text: 'Buy apples').toJson());

        // client2 make changes and sent them to the server
        client2TodoListHandler
          ..insert(0, const _Todo(text: 'Buy bread').toJson())
          ..insert(1, const _Todo(text: 'Buy cheese').toJson());

        await reconnectClient1(time);

        expect(getTodoList(client1TodoListHandler), hasLength(4));
        expectSameList();
      });

      roomTest(
          'should align clients -'
          ' client1 after sync occurs must align also with a server snapshot',
          (time) async {
        await breakClient1(time);

        // client1 makes changes during sync problems
        // (none is sent to the server)
        client1TodoListHandler
          ..insert(0, const _Todo(text: 'Buy milk').toJson())
          ..insert(1, const _Todo(text: 'Buy apples').toJson());

        // client2 make changes and sent them to the server
        client2TodoListHandler
          ..insert(0, const _Todo(text: 'Buy bread').toJson())
          ..insert(1, const _Todo(text: 'Buy cheese').toJson());

        await time.flush();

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

        await time.complete(
          () => server.broadcastMessage(
            CentralMessage.documentStatus(
              documentId: documentId,
              versionVector: document.getVersionVector(),
              changes: changes,
              snapshot: snapshot,
            ),
          ),
        );

        await time.flush();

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

        await reconnectClient1(time);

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

      roomTest('should handle explicit client disconnection', (time) async {
        expect(client1.connectionStatusValue, ConnectionStatus.connected);
        expect(client1.sessionId, isNotNull);

        // Explicitly disconnect the client
        await time.complete(client1.disconnect);

        expect(client1.connectionStatusValue, ConnectionStatus.disconnected);
        expect(client1.sessionId, isNull);
      });

      roomTest(
        'should handle simulated disconnection and reconnect with new session',
        (time) async {
          // Use client1 which already has dynamic transport factory
          // Store initial session ID
          final initialSessionId = client1.sessionId!;
          expect(initialSessionId, isNotNull);
          expect(client1.connectionStatusValue, ConnectionStatus.connected);

          // Simulate a permanent client1 disconnection
          await loseClient1(time);

          // Make the server reachable again for the reconnection
          final linkCountBefore = client1Connector.links.length;
          client1Connector.reachable = true;

          expect(
            serverMessagesSent,
            isNot(contains(isA<DocumentStatusMessage>())),
          );

          // Client1 reconnects - this will call transportFactory again
          // which will now open a new connection
          final reconnected = await time.complete(client1.connect);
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

          await time.flush();
          expect(
            serverMessagesSent,
            isNot(contains(isA<DocumentStatusMessage>())),
            reason: 'No reason to request a document status after reconnection',
          );
        },
      );

      roomTest('should client1 from error state to connected', (time) async {
        await loseClient1(time);

        client2TodoListHandler
          ..insert(
            0,
            const _Todo(text: 'Buy bread').toJson(),
          )
          ..insert(
            1,
            const _Todo(text: 'Buy milk').toJson(),
          );

        await time.flush();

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

        await time.flush();

        expect(client1.document.exportChanges().length, 1);
        expect(client2.document.exportChanges().length, 2);
        expect(serverDoc.exportChanges().length, 2);

        // take a snapshot of the server and broadcast it to clients
        final snap = await registry.createSnapshot(documentId);
        serverDoc = (await registry.getDocument(documentId))!;

        await time.complete(
          () => server.broadcastMessage(
            CentralMessage.documentStatus(
              documentId: documentId,
              snapshot: snap,
              changes: serverDoc.exportChanges(),
              versionVector: serverDoc.getVersionVector(),
            ),
          ),
        );

        await time.flush();

        expect(client1.document.exportChanges().length, 1);
        expect(client2.document.exportChanges().length, 0);
        expect(serverDoc.exportChanges().length, 0);

        // reconnect client1
        client1Connector.reachable = true;
        expect(await time.complete(client1.connect), isTrue);
        await time.flush();

        // now client1 should be sync with server and client2
        expect(client1.document.exportChanges().length, 1);
        expect(client2.document.exportChanges().length, 1);
        expect(serverDoc.exportChanges().length, 1);
        expectSameList();
      });

      roomTest('should send message to client', (time) async {
        final clientId = client1.sessionId!;
        final timestamp = DateTime(1997, 11, 12).millisecondsSinceEpoch;

        await time.complete(
          () => server.sendMessageToClient(
            clientId,
            Message.pong(
              documentId: documentId,
              originalTimestamp: timestamp,
              responseTimestamp: timestamp,
            ),
          ),
        );
        await time.flush();

        expect(
          client1MessagesReceived
              .whereType<PongMessage>()
              .map((pong) => pong.originalTimestamp),
          [timestamp],
        );
        expect(client2MessagesReceived.whereType<PongMessage>(), isEmpty);
      });

      group('plugins system', () {
        roomTest('should setup plugins correctly', (time) async {
          expect(testPluginServer.sessionDocumentRegisteredCount, 2);
          expect(testPluginServer.sessionNewSessionCount, 2);

          expect(testPluginClient1.connectedCount, 1);
          expect(testPluginClient2.connectedCount, 1);

          expect(testPluginServer.sessionMessageCount, 0);
          expect(testPluginClient1.messageCount, 0);
          expect(testPluginClient2.messageCount, 0);
        });

        roomTest('should communicate with plugins', (time) async {
          await time.complete(() => testPluginServer.sendCount(documentId));

          await time.flush();

          expect(testPluginClient1.count, equals(1));
          expect(testPluginClient2.count, equals(1));

          await time.complete(testPluginClient1.sendCount);

          await time.flush();

          expect(testPluginServer.count, equals(2));
        });

        roomTest('should dispose plugins correctly', (time) async {
          await time.complete(client1.disconnect);
          await time.complete(client2.disconnect);
          time.run(() {
            client1.dispose();
            client2.dispose();
          });

          await time.complete(server.dispose);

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

      setUp(() {
        ClientAwarenessPlugin clientPlugin() => ClientAwarenessPlugin(
              throttleDuration: const Duration(milliseconds: 10),
            );
        serverPlugins = [serverAwarenessPlugin = ServerAwarenessPlugin()];
        client1Plugins = [client1AwarenessPlugin = clientPlugin()];
        client2Plugins = [client2AwarenessPlugin = clientPlugin()];
      });

      roomTest('should communicate correctly', (time) async {
        // update client awareness
        time.run(
          () => client1AwarenessPlugin.updateLocalState({
            'positionX': 0,
            'positionY': 0,
          }),
        );
        await time.flush();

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
          isClientAwareness(client1Awareness),
        );
        expect(
          client2AwarenessPlugin.awareness.states[client1Id],
          isClientAwareness(client1Awareness),
        );

        expect(
          client1AwarenessPlugin.myState,
          isClientAwareness(client1Awareness),
        );
        expect(
          client2AwarenessPlugin.myState,
          isClientAwareness(
            ClientAwareness(
              clientId: client2Id,
              metadata: {},
            ),
          ),
        );

        // wait throttle duration
        await time.elapse(const Duration(milliseconds: 20));

        time.run(() => client1AwarenessPlugin.requestState(documentId));

        // wait throttle duration
        await time.elapse(const Duration(milliseconds: 20));

        // update clients awareness after client1 throttle duration
        time.run(() {
          client2AwarenessPlugin.updateLocalState({
            'positionX': 1,
            'positionY': 1,
          });
          client1AwarenessPlugin.updateLocalState({
            'positionX': 10,
            'positionY': 10,
          });
        });

        // wait throttle duration
        await time.elapse(const Duration(milliseconds: 20));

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
          isClientAwareness(
            client1Awareness,
          ),
        );
        expect(
          client2AwarenessPlugin.myState,
          isClientAwareness(client2Awareness),
        );

        await time.flush();

        expect(
          client1AwarenessPlugin.awareness,
          isDocumentAwareness(
            DocumentAwareness(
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
          isDocumentAwareness(
            DocumentAwareness(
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

  group('A client with a snapshot of its own', () {
    const documentId = 'doc';

    late FakeTime time;
    late InMemoryCRDTServerRegistry registry;
    late CentralSessionHost server;
    late List<_TextClient> clients;

    Future<void> startServer({int? alignedCompactAfter}) async {
      registry = InMemoryCRDTServerRegistry();
      await registry.addDocument(documentId);
      server = time.run(
        () => CentralSessionHost(
          serverRegistry: registry,
          alignedCompactAfter: alignedCompactAfter,
        ),
      );
      await time.complete(server.start);
    }

    /// Replaces the server with an empty one.
    Future<void> restartServer({int? alignedCompactAfter}) async {
      await time.complete(server.dispose);
      await startServer(alignedCompactAfter: alignedCompactAfter);
    }

    /// The text on the server, which opens no handler.
    Future<String> served() async {
      final document = (await registry.getDocument(documentId))!;
      final copy = CRDTDocument()
        ..import(
          snapshot: document.snapshot,
          changes: document.exportChanges(),
        );
      return CRDTFugueTextHandler(copy, 'text').value;
    }

    /// A client that has not connected yet.
    _TextClient build([Snapshot? restored]) => time.run(() {
          final document = CRDTDocument(documentId: documentId);
          if (restored != null) {
            document.importSnapshot(restored);
          }
          final connector = InMemoryConnector(
            accept: (connection) => server.acceptConnection(connection),
          );
          final client = TransportCentralClient(
            document: document,
            author: document.peerId,
            connector: connector,
          );
          final faults = <SyncFault>[];
          client.faults.listen(faults.add);
          final setup = _TextClient(
            client,
            connector,
            CRDTFugueTextHandler(document, 'text'),
            faults,
          );
          clients.add(setup);
          return setup;
        });

    Future<void> connect(_TextClient client) async =>
        expect(await time.complete(client.client.connect), isTrue);

    Future<void> insert(_TextClient client, String text) async {
      time.run(() => client.text.insert(client.text.length, text));
      await time.flush();
    }

    void clientTest(String description, Future<void> Function() body) =>
        test(description, () {
          return fakeTime((fakeTime) async {
            time = fakeTime;
            clients = [];
            await body();
            await time.complete(() async {
              for (final client in clients) {
                client.client.dispose();
              }
              await server.dispose();
            });
          });
        });

    clientTest('gets what the others wrote', () async {
      await startServer();
      final writer = build();
      final other = build();
      await connect(writer);
      await connect(other);
      await insert(writer, 'a');
      await time.complete(() => registry.createSnapshot(documentId));
      await time.flush();
      await insert(writer, 'b');
      time.run(writer.client.document.takeSnapshot);
      await time.complete(writer.client.disconnect);
      await insert(other, 'c');

      await connect(writer);

      expect(writer.text.value, 'abc');
      expect(writer.status, ConnectionStatus.connected);
      expect(writer.faults, isEmpty);
      await insert(writer, 'd');
      expect(await served(), 'abcd');
      expect(other.text.value, 'abcd');
    });

    clientTest('sends its edits again after a send that failed', () async {
      await startServer();
      final writer = build();
      await insert(writer, 'off');
      time.run(() {
        writer.client.document.takeSnapshot(pruneHistory: false);
      });
      await insert(writer, 'line');
      final other = build();
      await connect(other);
      time.run(
        () => CRDTFugueTextHandler(other.client.document, 'title')
            .insert(0, 'title'),
      );
      await time.flush();
      await time.complete(() => registry.createSnapshot(documentId));
      writer.connector.onLocalSend = (data) {
        if (wireCodec.decode(data) is ChangesMessage) {
          throw StateError('broken');
        }
      };
      time.run(() => unawaited(writer.client.connect()));
      await time.flush();
      expect(await served(), isEmpty);

      writer.connector.onLocalSend = null;
      await time.elapse(CentralProtocol.reconnectInterval);

      expect(await served(), 'offline');
      expect(other.text.value, 'offline');
      expect(writer.faults.single.kind, SyncFaultKind.connection);
      expect(writer.status, ConnectionStatus.connected);
    });

    clientTest('keeps the edits that no message can carry', () async {
      await startServer(alignedCompactAfter: 1);
      final writer = build();
      await insert(writer, 'offline');
      time.run(writer.client.document.takeSnapshot);

      await connect(writer);
      final other = build();
      await connect(other);
      for (var i = 0; i < 3; i++) {
        await insert(writer, '!');
        await insert(other, '$i');
        await time.elapse(const Duration(minutes: 1));
      }
      await time.complete(writer.client.requestSync);

      expect(writer.status, ConnectionStatus.error);
      expect(writer.faults.single.kind, SyncFaultKind.data);
      expect(
        writer.text.value.replaceAll(RegExp(r'\d'), ''),
        'offline!!!',
      );
      expect(writer.text.value, hasLength(13));
      expect(await served(), '012');
      expect(other.status, ConnectionStatus.connected);
      expect(other.text.value, '012');
    });

    clientTest('keeps its text when the server restarts empty', () async {
      await startServer(alignedCompactAfter: 1);
      final writer = build();
      await connect(writer);
      await insert(writer, 'hel');
      await insert(writer, 'lo');
      await time.elapse(const Duration(minutes: 1));
      expect(writer.client.document.exportChanges(), isEmpty);

      await restartServer(alignedCompactAfter: 1);
      await time.elapse(CentralProtocol.reconnectInterval);
      await insert(writer, '!');
      await insert(writer, '!');
      await time.elapse(const Duration(minutes: 1));

      expect(writer.text.value, 'hello!!');
      expect(await served(), isEmpty);
      expect(writer.status, ConnectionStatus.error);
      expect(
        writer.faults.map((fault) => fault.kind),
        [SyncFaultKind.connection, SyncFaultKind.data],
      );
    });

    clientTest('goes on once another client brings back the rest', () async {
      await startServer();
      final writer = build();
      final keeper = build();
      await connect(writer);
      await connect(keeper);
      for (final char in 'hello'.split('')) {
        await insert(writer, char);
      }
      time.run(writer.client.document.takeSnapshot);
      keeper.connector.reachable = false;
      await restartServer();
      await time.elapse(CentralProtocol.reconnectInterval);
      await insert(writer, '!');
      expect(writer.status, ConnectionStatus.error);
      expect(await served(), isEmpty);

      keeper.connector.reachable = true;
      await time.elapse(CentralProtocol.reconnectInterval);

      expect(writer.status, ConnectionStatus.connected);
      expect(await served(), 'hello!');
      expect(writer.text.value, 'hello!');
      expect(keeper.text.value, 'hello!');
      expect(keeper.status, ConnectionStatus.connected);
      expect(writer.faults, hasLength(2));
    });

    clientTest('is not stopped after an aligned snapshot', () async {
      await startServer(alignedCompactAfter: 1);
      final writer = build();
      final other = build();
      await connect(writer);
      await connect(other);
      for (var i = 0; i < 3; i++) {
        await insert(writer, 'a');
        await insert(other, 'b');
        await time.elapse(const Duration(minutes: 1));
        expect(writer.client.document.exportChanges(), isEmpty);
        expect(other.client.document.exportChanges(), isEmpty);
        writer.connector.lastLink.breakLink();
        await time.elapse(CentralProtocol.reconnectInterval);
        expect(writer.status, ConnectionStatus.connected);
      }

      expect(
        writer.faults.map((fault) => fault.kind).toSet(),
        {SyncFaultKind.connection},
      );
      expect(other.faults, isEmpty);
      expect(await served(), 'ababab');
      expect(writer.text.value, 'ababab');
      expect(other.text.value, 'ababab');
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

    CentralSessionHost? server;
    late List<TransportCentralClient> clients;
    late Map<TransportCentralClient, CRDTFugueTextHandler> texts;
    late Map<TransportCentralClient, InMemoryConnector> connectors;

    Future<void> close() async {
      for (final client in clients) {
        client.dispose();
      }
      clients.clear();
      await server?.dispose();
      server = null;
    }

    tearDown(close);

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
      final host = server = CentralSessionHost(
        serverRegistry: registry,
        maxBufferSize: maxBufferSize,
        maxFrameSize: maxFrameSize,
        maxMessageSize: maxMessageSize,
        messageCodec: messageCodec,
      );
      await host.start();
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
        accept: server!.acceptConnection,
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

    /// Runs [body] in simulated time, then closes what it opened.
    Future<void> inFakeTime(Future<void> Function(FakeTime time) body) =>
        fakeTime((time) async {
          try {
            await body(time);
          } finally {
            await time.complete(close);
          }
        });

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

    test('a ping goes between the fragments of a large message', () {
      return inFakeTime((time) async {
        await time.complete(startServer);
        final sent = <List<int>>[];
        final writer = await time.complete(
          () => connectClient(
            sent: sent,
            maxFrameSize: FrameFragmenter.minFrameSize,
            sendDelay: const Duration(milliseconds: 2),
            pingInterval: const Duration(milliseconds: 10),
          ),
        );
        final reader = await time.complete(connectClient);

        final text = 'x' * 2000;
        time.run(() => insert(writer, text));
        await time.elapse(const Duration(seconds: 1));

        expect(textOf(reader), text);
        expect(
          sent.duringFragments.messages(wireCodec).whereType<PingMessage>(),
          isNotEmpty,
        );
        expect(writer.connectionStatusValue, ConnectionStatus.connected);
      });
    });

    test('a long upload on a buffering transport keeps the connection', () {
      return inFakeTime((time) async {
        await time.complete(startServer);
        final writer = await time.complete(
          () => connectClient(
            // About one second for the change below.
            uploadBandwidth: 256 * 1024,
            pingInterval: const Duration(milliseconds: 20),
            pingTimeout: const Duration(milliseconds: 300),
          ),
        );
        final reader = await time.complete(connectClient);
        final statuses = <ConnectionStatus>[];
        writer.connectionStatus.listen(statuses.add);

        final text = 'x' * 10000;
        time.run(() => insert(writer, text));
        // Longer than the ping timeout, and the upload still goes on.
        await time.elapse(const Duration(milliseconds: 500));
        expect(textOf(reader), isEmpty);
        await time.elapse(const Duration(seconds: 2));

        expect(textOf(reader), text);
        expect(statuses, isNot(contains(ConnectionStatus.reconnecting)));
        expect(connectors[writer]!.links, hasLength(1));
      });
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
class _TextClient {
  _TextClient(this.client, this.connector, this.text, this.faults);

  final TransportCentralClient client;
  final InMemoryConnector connector;
  final CRDTFugueTextHandler text;
  final List<SyncFault> faults;

  ConnectionStatus get status => client.connectionStatusValue;
}

class _ClientSetup {
  _ClientSetup(this.client, this.connector);

  final TransportCentralClient client;
  final InMemoryConnector connector;
}
