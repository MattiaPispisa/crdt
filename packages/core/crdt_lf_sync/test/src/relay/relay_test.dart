// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/relay_client.dart';
import 'package:crdt_lf_sync/relay_server.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:test/test.dart';

import '../utils/awareness.dart';
import '../utils/fake_time.dart';
import '../utils/in_memory_transport.dart';
import '../utils/original_fault.dart';
import '../utils/slow_store.dart';
import '../utils/wire.dart';

/// A relay client bound to the in-memory transport, with the connector that
/// can make the relay unreachable and reachable again for reconnection tests.
class _ClientSetup {
  _ClientSetup(this.client, this.connector);

  final TransportRelayClient client;
  final InMemoryConnector connector;
}

void main() {
  group('Transport relay integration', () {
    const roomId = 'room-1';
    const handlerId = 'content';
    const reconnectDelay = Duration(milliseconds: 10);

    final codec = JsonMessageCodec<Message>(
      toJson: (message) => message.toJson(),
      fromJson: (json) => RelayMessage.fromJson(json) ?? Message.fromJson(json),
    );

    late InMemoryRelayStore store;
    late RelaySessionHost server;
    late List<TransportRelayClient> clients;

    late FakeTime time;

    /// A test that runs in simulated time, on an empty [store].
    void roomTest(String description, Future<void> Function() body) {
      test(description, () {
        return fakeTime((fakeTime) async {
          time = fakeTime;
          store = InMemoryRelayStore();
          clients = [];

          await body();

          await time.complete(() async {
            for (final client in clients) {
              client.dispose();
            }
            await server.dispose();
          });
        });
      });
    }

    Future<void> startServer({
      RelayCompactionCoordinator? compaction,
      List<ServerSyncPlugin>? plugins,
      MessageCodec<Message>? messageCodec,
      int? maxBufferSize,
      int? maxFrameSize,
      int? maxMessageSize,
    }) async {
      server = time.run(
        () => RelaySessionHost(
          store: store,
          compaction: compaction,
          messageCodec: messageCodec ?? codec,
          plugins: plugins,
          maxBufferSize: maxBufferSize,
          maxFrameSize: maxFrameSize,
          maxMessageSize: maxMessageSize,
        ),
      );
      expect(await time.complete(server.start), isTrue);
    }

    /// Setup a relay client connected to the server through a fresh
    /// in-memory connection.
    Future<_ClientSetup> setupClient({
      required String documentId,
      List<ClientSyncPlugin>? plugins,
      CRDTDocument? restored,
      List<List<int>>? sent,
      List<List<int>>? received,
      Duration? sendDelay,
      Duration? pingInterval,
      Duration? handshakeTimeout,
      int? maxBufferSize,
      int? maxFrameSize,
      int? maxMessageSize,
      bool connects = true,
    }) async {
      final connector = InMemoryConnector(
        accept: server.acceptConnection,
        onLocalSend: sent?.add,
        onRemoteSend: received?.add,
        sendDelay: sendDelay,
      );

      final client = time.run(() {
        final document = restored ?? CRDTDocument(documentId: documentId);
        return TransportRelayClient(
          document: document,
          author: document.peerId,
          messageCodec: codec,
          reconnectBaseDelay: reconnectDelay,
          reconnectMaxDelay: reconnectDelay * 4,
          reconnectJitter: Duration.zero,
          connector: connector,
          plugins: plugins,
          pingInterval: pingInterval,
          handshakeTimeout: handshakeTimeout,
          maxBufferSize: maxBufferSize,
          maxFrameSize: maxFrameSize,
          maxMessageSize: maxMessageSize,
        );
      });
      clients.add(client);

      expect(await time.complete(client.connect), connects);

      return _ClientSetup(client, connector);
    }

    /// Cuts the connection of [setup], and keeps the relay unreachable.
    Future<void> goOffline(_ClientSetup setup) async {
      await time.complete(setup.connector.goOffline);
      expect(setup.client.connectionStatusValue, ConnectionStatus.reconnecting);
    }

    roomTest('two clients converge through the relay', () async {
      await startServer();

      final setup1 = await setupClient(documentId: roomId);
      final setup2 = await setupClient(documentId: roomId);
      final handler1 = CRDTFugueTextHandler(setup1.client.document, handlerId);
      final handler2 = CRDTFugueTextHandler(setup2.client.document, handlerId);

      handler1.insert(0, 'hello');
      handler2.insert(0, 'world');

      await time.flush();

      expect(handler1.value, handler2.value);
      expect(handler1.value, anyOf('helloworld', 'worldhello'));

      // The relay persisted the blobs without interpreting them.
      expect(await store.logLength(roomId), greaterThan(0));
      expect(setup1.client.pendingChangesCount, 0);
      expect(setup2.client.pendingChangesCount, 0);
    });

    roomTest('a late joiner catches up from the welcome', () async {
      await startServer();

      final setup1 = await setupClient(documentId: roomId);
      CRDTFugueTextHandler(setup1.client.document, handlerId)
          .insert(0, 'hello');
      await time.flush();
      expect(setup1.client.pendingChangesCount, 0);
      expect(setup1.client.lastKnownSeq, greaterThan(0));

      final setup2 = await setupClient(documentId: roomId);
      final handler2 = CRDTFugueTextHandler(setup2.client.document, handlerId);

      await time.flush();
      expect(handler2.value, 'hello');
      expect(setup2.client.lastKnownSeq, setup1.client.lastKnownSeq);
    });

    roomTest('unacked changes survive a reconnect and reach the other client',
        () async {
      await startServer();

      final setup1 = await setupClient(documentId: roomId);
      final setup2 = await setupClient(documentId: roomId);
      final handler1 = CRDTFugueTextHandler(setup1.client.document, handlerId);
      final handler2 = CRDTFugueTextHandler(setup2.client.document, handlerId);

      await goOffline(setup1);

      // Edit while offline: the change is queued, not lost.
      handler1.insert(0, 'offline');
      await time.flush();
      expect(setup1.client.pendingChangesCount, greaterThan(0));

      setup1.connector.reachable = true;
      await time.elapse(reconnectDelay);

      expect(handler2.value, 'offline');
      expect(setup1.client.pendingChangesCount, 0);
    });

    roomTest('a restart reaches the other client with what was written offline',
        () async {
      await startServer();

      final setup1 = await setupClient(documentId: roomId);
      final setup2 = await setupClient(documentId: roomId);
      final handler1 = CRDTFugueTextHandler(setup1.client.document, handlerId);
      final handler2 = CRDTFugueTextHandler(setup2.client.document, handlerId);

      await goOffline(setup1);

      handler1.insert(0, 'offline');
      await time.flush();

      // The device is closed: the outbox goes with the process. What a
      // persistence adapter wrote down is the changes themselves.
      final stored = setup1.client.document.exportChanges();
      setup1.client.dispose();

      // Next launch. Every stored change reaches the document through
      // `importChanges`, so it is imported, never local — nothing but the
      // welcome reconciliation would ever push it.
      final restored =
          CRDTDocument(peerId: PeerId.generate(), documentId: roomId)
            ..importChanges(stored);
      final setup3 = await setupClient(documentId: roomId, restored: restored);

      await time.flush();

      expect(handler2.value, 'offline');
      expect(setup3.client.pendingChangesCount, 0);
    });

    roomTest('compaction truncates the log and late joiners still converge',
        () async {
      await startServer(
        compaction: RelayCompactionCoordinator(logCompactThreshold: 3),
      );

      final setup1 = await setupClient(documentId: roomId);
      final handler1 = CRDTFugueTextHandler(setup1.client.document, handlerId);

      // One change per insert: enough pushes to cross the threshold.
      for (var i = 0; i < 6; i++) {
        handler1.insert(i, 'a');
        await time.flush();
      }

      final snapshot = (await store.getSnapshot(roomId))!;
      expect(snapshot.upToSeq, greaterThan(3));
      expect(
        await store.logLength(roomId),
        lessThan(await store.lastSeq(roomId)),
        reason: 'the covered log entries must be deleted',
      );

      final setup2 = await setupClient(documentId: roomId);
      final handler2 = CRDTFugueTextHandler(setup2.client.document, handlerId);
      await time.flush();
      expect(handler2.value, 'aaaaaa');
      expect(handler1.value, 'aaaaaa');
    });

    group('with a store that takes time,', () {
      late SlowStore slow;
      late _ClientSetup writer;
      late CRDTFugueTextHandler text;
      late CRDTFugueTextHandler readerText;

      void slowTest(String description, Future<void> Function() body) {
        roomTest(description, () async {
          store = slow = SlowStore();
          await startServer();
          writer = await setupClient(documentId: roomId);
          text = CRDTFugueTextHandler(writer.client.document, handlerId);
          final reader = await setupClient(documentId: roomId);
          readerText = CRDTFugueTextHandler(reader.client.document, handlerId);
          await body();
        });
      }

      slowTest('an edit just before the connection ends reaches the other',
          () async {
        final gate = Completer<void>();
        SlowStore.once(slow.after, StoreCall.append, () => gate.future);
        time.run(() => text.insert(0, 'hello'));
        await time.flush();
        await goOffline(writer);

        time.run(gate.complete);
        await time.flush();
        expect(readerText.value, 'hello');

        writer.connector.reachable = true;
        await time.elapse(reconnectDelay * 4);
        expect(writer.client.pendingChangesCount, 0);
        time.run(() => text.insert(5, ' world'));
        await time.flush();
        expect(readerText.value, 'hello world');
        expect(text.value, 'hello world');
      });

      slowTest('an edit the relay fails to save once arrives all the same',
          () async {
        SlowStore.once(
          slow.before,
          StoreCall.append,
          OriginalFault().raise,
        );
        time.run(() => text.insert(0, 'x'));
        await time.flush();
        time.run(() => text.insert(1, 'y'));

        await time.elapse(const Duration(seconds: 11));

        expect(readerText.value, 'xy');
        expect(writer.client.pendingChangesCount, 0);
        expect(writer.connector.links, hasLength(2));
      });

      slowTest('a relay that saves nothing is not dialed all the time',
          () async {
        slow.before[StoreCall.append] = OriginalFault().raise;
        time.run(() => text.insert(0, 'x'));

        await time.elapse(const Duration(minutes: 1));

        expect(writer.connector.links.length, inInclusiveRange(2, 7));
        expect(writer.client.pendingChangesCount, 1);
      });

      slowTest('a compaction during a join leaves nothing out', () async {
        time.run(() => text.insert(0, 'abc'));
        await time.flush();
        final snapshot = base64Encode(
          writer.client.document.takeSnapshot(pruneHistory: false).toBytes(),
        );
        SlowStore.once(
          slow.after,
          StoreCall.getSnapshot,
          () => slow.saveSnapshot(
            roomId,
            RelaySnapshotRecord(blob: snapshot, upToSeq: 1),
          ),
        );

        final late = await setupClient(documentId: roomId);

        expect(
          CRDTFugueTextHandler(late.client.document, handlerId).value,
          'abc',
        );
        expect(late.client.lastKnownSeq, 1);
      });
    });

    roomTest('awareness flows through the relay', () async {
      final serverAwareness = ServerAwarenessPlugin();
      await startServer(plugins: [serverAwareness]);

      const throttle = Duration(milliseconds: 10);
      final client1Awareness = ClientAwarenessPlugin(
        throttleDuration: throttle,
      );
      final client2Awareness = ClientAwarenessPlugin(
        throttleDuration: throttle,
      );

      final setup1 = await setupClient(
        documentId: roomId,
        plugins: [client1Awareness],
      );
      await setupClient(
        documentId: roomId,
        plugins: [client2Awareness],
      );

      final client1Id = setup1.client.sessionId!;
      time.run(() => client1Awareness.updateLocalState({'cursor': 3}));
      await time.elapse(throttle);

      expect(
        client2Awareness.awareness.states[client1Id],
        isClientAwareness(
          ClientAwareness(
            clientId: client1Id,
            metadata: {'cursor': 3},
          ),
        ),
      );

      // Presence is ephemeral: nothing about awareness is persisted.
      expect(await store.logLength(roomId), 0);
    });

    group('large messages', () {
      // A relay from before fragments: it neither declares nor reads the
      // field.
      final oldRelayCodec = JsonMessageCodec<Message>(
        toJson: (message) => message.toJson()..remove('acceptsFragments'),
        fromJson: (json) {
          json.remove('acceptsFragments');
          return RelayMessage.fromJson(json) ?? Message.fromJson(json);
        },
      );

      roomTest(
          'a message larger than maxBufferSize arrives, both ways and from a '
          'late joiner', () async {
        const limits = (buffer: 8 * 1024, frame: 2048);
        await startServer(
          maxBufferSize: limits.buffer,
          maxFrameSize: limits.frame,
        );
        final sent = <List<int>>[];
        final received = <List<int>>[];
        final writer = await setupClient(
          documentId: roomId,
          sent: sent,
          maxBufferSize: limits.buffer,
          maxFrameSize: limits.frame,
        );
        final reader = await setupClient(
          documentId: roomId,
          received: received,
          maxBufferSize: limits.buffer,
        );
        final readerText =
            CRDTFugueTextHandler(reader.client.document, handlerId);

        final text = 'x' * 5000;
        CRDTFugueTextHandler(writer.client.document, handlerId).insert(0, text);
        await time.flush();
        expect(readerText.value, text);

        expect(sent.fragments, isNotEmpty);
        expect(received.fragments, isNotEmpty);

        // A late joiner gets the whole room in a fragmented welcome, and then
        // fragments its own large messages.
        final lateSent = <List<int>>[];
        final late = await setupClient(
          documentId: roomId,
          sent: lateSent,
          maxBufferSize: limits.buffer,
          maxFrameSize: limits.frame,
        );
        final lateText = CRDTFugueTextHandler(late.client.document, handlerId);
        await time.flush();
        expect(lateText.value, text);

        final reply = 'y' * 5000;
        lateText.insert(0, reply);
        await time.flush();
        expect(readerText.value, reply + text);

        expect(lateSent.fragments, isNotEmpty);
        expect(
          late.client.connectionStatusValue,
          ConnectionStatus.connected,
        );
      });

      roomTest('a relay that does not declare fragments gets whole frames',
          () async {
        await startServer(messageCodec: oldRelayCodec);
        final sent = <List<int>>[];
        final received = <List<int>>[];
        final writer = await setupClient(
          documentId: roomId,
          sent: sent,
          maxFrameSize: 2048,
        );
        final reader = await setupClient(
          documentId: roomId,
          received: received,
        );
        final readerText =
            CRDTFugueTextHandler(reader.client.document, handlerId);

        final text = 'x' * 5000;
        CRDTFugueTextHandler(writer.client.document, handlerId).insert(0, text);
        await time.flush();
        expect(readerText.value, text);

        expect(sent.fragments, isEmpty);
        expect(
          sent.messages(codec).whereType<RelayPushMessage>(),
          hasLength(1),
        );
        expect(received.fragments, isEmpty);
      });

      roomTest('a pong goes between the fragments of a large message',
          () async {
        await startServer(maxFrameSize: FrameFragmenter.minFrameSize);
        final writer = await setupClient(documentId: roomId);
        final received = <List<int>>[];
        final reader = await setupClient(
          documentId: roomId,
          received: received,
          sendDelay: const Duration(milliseconds: 2),
          pingInterval: const Duration(milliseconds: 10),
        );
        final readerText =
            CRDTFugueTextHandler(reader.client.document, handlerId);

        final text = 'x' * 2000;
        CRDTFugueTextHandler(writer.client.document, handlerId).insert(0, text);
        await time.elapse(const Duration(milliseconds: 200));
        expect(readerText.value, text);

        expect(
          received.duringFragments.messages(codec).whereType<PongMessage>(),
          isNotEmpty,
        );
        expect(reader.client.connectionStatusValue, ConnectionStatus.connected);
      });

      roomTest(
          'a message over the relay maxMessageSize is refused with a fault',
          () async {
        await startServer(maxMessageSize: 4096);
        final events = <ServerEvent>[];
        server.serverEvents.listen(events.add);
        final received = <List<int>>[];
        final writer = await setupClient(
          documentId: roomId,
          received: received,
        );
        final faults = <SyncFault>[];
        writer.client.faults.listen(faults.add);

        CRDTFugueTextHandler(writer.client.document, handlerId)
            .insert(0, 'x' * 5000);
        await time.flush();

        expect(
          received.messages(codec).whereType<ErrorMessage>().single.code,
          Protocol.errorMessageTooLarge,
        );
        expect(
          faults.single.error,
          isA<ErrorMessage>().having(
            (e) => e.code,
            'code',
            Protocol.errorMessageTooLarge,
          ),
        );
        expect(
          events.map((e) => e.message),
          contains(contains('larger than 4096 bytes')),
        );
        expect(await store.logLength(roomId), 0);
        expect(writer.client.pendingChangesCount, greaterThan(0));
        expect(writer.client.connectionStatusValue, ConnectionStatus.connected);
      });

      roomTest('a welcome slower than the handshake timeout joins', () async {
        await startServer(maxFrameSize: FrameFragmenter.minFrameSize);
        final writer = await setupClient(documentId: roomId);
        final text = 'x' * 1000;
        CRDTFugueTextHandler(writer.client.document, handlerId).insert(0, text);
        await time.flush();
        expect(writer.client.lastKnownSeq, greaterThan(0));

        const handshakeTimeout = Duration(milliseconds: 100);
        final received = <List<int>>[];
        final start = time.async.elapsed;
        final late = await setupClient(
          documentId: roomId,
          received: received,
          sendDelay: const Duration(milliseconds: 5),
          handshakeTimeout: handshakeTimeout,
        );

        expect(time.async.elapsed - start, greaterThan(handshakeTimeout));
        expect(late.connector.links, hasLength(1));
        expect(
          CRDTFugueTextHandler(late.client.document, handlerId).value,
          text,
        );
      });

      roomTest('a welcome over the client maxMessageSize stops the client',
          () async {
        await startServer(maxFrameSize: 2048);
        final writer = await setupClient(documentId: roomId);
        CRDTFugueTextHandler(writer.client.document, handlerId)
            .insert(0, 'x' * 5000);
        await time.flush();
        expect(writer.client.lastKnownSeq, greaterThan(0));

        final late = await setupClient(
          documentId: roomId,
          maxMessageSize: 4096,
          handshakeTimeout: const Duration(milliseconds: 50),
          connects: false,
        );

        expect(late.client.connectionStatusValue, ConnectionStatus.error);
        expect(late.client.lastFault!.reason, contains('maxMessageSize'));
        expect(
          late.client.lastFault!.error,
          isA<FragmentReassemblyException>(),
        );
        await time.elapse(reconnectDelay * 20);
        expect(late.connector.links, hasLength(1));
        expect(late.connector.lastLink.local.isConnected, isFalse);
      });

      roomTest(
          'pending changes larger than maxMessageSize go in several pushes',
          () async {
        const limit = 64 * 1024;
        await startServer(maxMessageSize: limit);
        final offline = CRDTDocument(documentId: roomId);
        final offlineText = CRDTFugueTextHandler(offline, handlerId);
        // About 28 KB of base64 each: together past the limit.
        for (var i = 0; i < 4; i++) {
          offlineText.insert(0, '$i' * 1000);
        }

        final sent = <List<int>>[];
        await setupClient(
          documentId: roomId,
          restored: offline,
          sent: sent,
          maxMessageSize: limit,
        );
        final reader = await setupClient(documentId: roomId);
        final readerText =
            CRDTFugueTextHandler(reader.client.document, handlerId);

        await time.flush();
        expect(readerText.value, offlineText.value);
        expect(
          sent.messages(codec).whereType<RelayPushMessage>(),
          hasLength(2),
        );
      });
    });

    roomTest('rooms are isolated on a multi-room server', () async {
      await startServer();

      final received = <List<int>>[];
      final setupA1 = await setupClient(documentId: 'room-a');
      final setupA2 = await setupClient(documentId: 'room-a');
      final setupB = await setupClient(
        documentId: 'room-b',
        received: received,
      );
      final handlerA2 =
          CRDTFugueTextHandler(setupA2.client.document, handlerId);

      CRDTFugueTextHandler(setupA1.client.document, handlerId)
          .insert(0, 'alpha');
      CRDTFugueTextHandler(setupB.client.document, handlerId).insert(0, 'beta');
      await time.flush();

      expect(handlerA2.value, 'alpha');
      expect(
        received.messages(codec),
        [isA<RelayWelcomeMessage>(), isA<RelayAckMessage>()],
      );
      expect(await store.roomIds, {'room-a', 'room-b'});
      expect(await store.logLength('room-a'), 1);
      expect(await store.logLength('room-b'), 1);
    });
  });
}
