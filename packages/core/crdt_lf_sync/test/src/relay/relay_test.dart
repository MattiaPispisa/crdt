// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/relay_client.dart';
import 'package:crdt_lf_sync/relay_server.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:test/test.dart';

import '../utils/awareness.dart';
import '../utils/in_memory_transport.dart';
import '../utils/wait_until.dart';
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

    final codec = JsonMessageCodec<Message>(
      toJson: (message) => message.toJson(),
      fromJson: (json) => RelayMessage.fromJson(json) ?? Message.fromJson(json),
    );

    late InMemoryRelayStore store;
    late RelaySessionHost server;
    late List<TransportRelayClient> clients;

    setUp(() {
      store = InMemoryRelayStore();
      clients = [];
    });

    tearDown(() async {
      for (final client in clients) {
        client.dispose();
      }
      await server.dispose();
    });

    Future<void> startServer({
      RelayCompactionCoordinator? compaction,
      List<ServerSyncPlugin>? plugins,
      MessageCodec<Message>? messageCodec,
      int? maxBufferSize,
      int? maxFrameSize,
      int? maxMessageSize,
    }) async {
      server = RelaySessionHost(
        store: store,
        compaction: compaction,
        messageCodec: messageCodec ?? codec,
        plugins: plugins,
        maxBufferSize: maxBufferSize,
        maxFrameSize: maxFrameSize,
        maxMessageSize: maxMessageSize,
      );
      expect(await server.start(), isTrue);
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

      final document = restored ??
          CRDTDocument(
            peerId: PeerId.generate(),
            documentId: documentId,
          );

      final client = TransportRelayClient(
        document: document,
        author: document.peerId,
        messageCodec: codec,
        // Fast, deterministic reconnects for the tests.
        reconnectBaseDelay: const Duration(milliseconds: 10),
        reconnectMaxDelay: const Duration(milliseconds: 40),
        reconnectJitter: Duration.zero,
        connector: connector,
        plugins: plugins,
        pingInterval: pingInterval,
        handshakeTimeout: handshakeTimeout,
        maxBufferSize: maxBufferSize,
        maxFrameSize: maxFrameSize,
        maxMessageSize: maxMessageSize,
      );
      clients.add(client);

      expect(await client.connect(), connects);

      return _ClientSetup(client, connector);
    }

    /// Polls [condition], which waits for a timer, in real time.
    Future<void> waitInRealTime(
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

    test('a late joiner catches up from the welcome', () async {
      await startServer();

      final setup1 = await setupClient(documentId: roomId);
      CRDTFugueTextHandler(setup1.client.document, handlerId)
          .insert(0, 'hello');
      await waitUntil(
        () =>
            setup1.client.pendingChangesCount == 0 &&
            setup1.client.lastKnownSeq > 0,
        reason: 'the edit must be acked before the late joiner connects',
      );

      final setup2 = await setupClient(documentId: roomId);
      final handler2 = CRDTFugueTextHandler(setup2.client.document, handlerId);

      await waitUntil(
        () => handler2.value == 'hello',
        reason: 'the late joiner must rebuild the state from the welcome',
      );
      expect(setup2.client.lastKnownSeq, setup1.client.lastKnownSeq);
    });

    test('unacked changes survive a reconnect and reach the other client',
        () async {
      await startServer();

      final setup1 = await setupClient(documentId: roomId);
      final setup2 = await setupClient(documentId: roomId);
      final handler1 = CRDTFugueTextHandler(setup1.client.document, handlerId);
      final handler2 = CRDTFugueTextHandler(setup2.client.document, handlerId);

      // Kill the current connection: reconnect attempts fail until the
      // relay is reachable again below.
      final dropped = setup1.client.connectionStatus
          .firstWhere((status) => !status.isConnected);
      unawaited(setup1.connector.goOffline());
      await dropped;

      // Edit while offline: the change is queued, not lost.
      handler1.insert(0, 'offline');
      await Future<void>.delayed(Duration.zero);
      expect(setup1.client.pendingChangesCount, greaterThan(0));

      // Bring the connection back through a fresh connection.
      setup1.connector.reachable = true;

      await waitInRealTime(
        () => handler2.value == 'offline',
        reason: 'the queued change must be delivered after the reconnect',
      );
      expect(setup1.client.pendingChangesCount, 0);
    });

    test('a restart reaches the other client with what was written offline',
        () async {
      await startServer();

      final setup1 = await setupClient(documentId: roomId);
      final setup2 = await setupClient(documentId: roomId);
      final handler1 = CRDTFugueTextHandler(setup1.client.document, handlerId);
      final handler2 = CRDTFugueTextHandler(setup2.client.document, handlerId);

      final dropped = setup1.client.connectionStatus
          .firstWhere((status) => !status.isConnected);
      unawaited(setup1.connector.goOffline());
      await dropped;

      handler1.insert(0, 'offline');
      await Future<void>.delayed(Duration.zero);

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

      await waitUntil(
        () => handler2.value.contains('offline'),
        reason: 'what was written offline must reach the other client',
      );
      await waitUntil(
        () => setup3.client.pendingChangesCount == 0,
        reason: 'the relay acks what the restarted client pushed',
      );
    });

    test('compaction truncates the log and late joiners still converge',
        () async {
      await startServer(
        compaction: RelayCompactionCoordinator(logCompactThreshold: 3),
      );

      final setup1 = await setupClient(documentId: roomId);
      final handler1 = CRDTFugueTextHandler(setup1.client.document, handlerId);

      // One change per insert: enough pushes to cross the threshold.
      for (var i = 0; i < 6; i++) {
        handler1.insert(i, 'a');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      await waitUntil(
        () async => await store.getSnapshot(roomId) != null,
        reason: 'crossing the log threshold must trigger a snapshot upload',
      );

      final snapshot = (await store.getSnapshot(roomId))!;
      expect(snapshot.upToSeq, greaterThan(3));
      expect(
        await store.logLength(roomId),
        lessThan(await store.lastSeq(roomId)),
        reason: 'the covered log entries must be deleted',
      );

      final setup2 = await setupClient(documentId: roomId);
      final handler2 = CRDTFugueTextHandler(setup2.client.document, handlerId);
      await waitUntil(
        () => handler2.value == 'aaaaaa',
        reason: 'a late joiner must rebuild from snapshot plus residual log',
      );
      expect(handler1.value, 'aaaaaa');
    });

    test('awareness flows through the relay', () async {
      final serverAwareness = ServerAwarenessPlugin();
      await startServer(plugins: [serverAwareness]);

      final client1Awareness = ClientAwarenessPlugin(
        throttleDuration: const Duration(milliseconds: 10),
      );
      final client2Awareness = ClientAwarenessPlugin(
        throttleDuration: const Duration(milliseconds: 10),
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
      client1Awareness.updateLocalState({'cursor': 3});

      await waitInRealTime(
        () =>
            client2Awareness.awareness.states[client1Id]?.metadata['cursor'] ==
            3,
        reason: "client2 must receive client1's awareness state",
      );
      expect(
        client2Awareness.awareness.states[client1Id],
        ClientAwarenessMatcher(
          clientAwareness: ClientAwareness(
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
        await waitUntil(
          () => readerText.value == text,
          reason: 'the reader gets the text',
        );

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
        await waitUntil(
          () => lateText.value == text,
          reason: 'the late joiner gets the text',
        );

        final reply = 'y' * 5000;
        lateText.insert(0, reply);
        await waitUntil(
          () => readerText.value == reply + text,
          reason: 'the reader gets the reply',
        );

        expect(lateSent.fragments, isNotEmpty);
        expect(
          late.client.connectionStatusValue,
          ConnectionStatus.connected,
        );
      });

      test('a relay that does not declare fragments gets whole frames',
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
        await waitUntil(
          () => readerText.value == text,
          reason: 'the reader gets the text',
        );

        expect(sent.fragments, isEmpty);
        expect(
          sent.messages(codec).whereType<RelayPushMessage>(),
          hasLength(1),
        );
        expect(received.fragments, isEmpty);
      });

      test('a pong goes between the fragments of a large message', () async {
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
        await waitInRealTime(() => readerText.value == text);

        expect(
          received.duringFragments.messages(codec).whereType<PongMessage>(),
          isNotEmpty,
        );
        expect(reader.client.connectionStatusValue, ConnectionStatus.connected);
      });

      test('a message over the relay maxMessageSize is refused with a fault',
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
        await waitUntil(
          () => faults.isNotEmpty,
          reason: 'the writer reports the refusal',
        );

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

      test('a welcome slower than the handshake timeout joins', () async {
        await startServer(maxFrameSize: FrameFragmenter.minFrameSize);
        final writer = await setupClient(documentId: roomId);
        final text = 'x' * 1000;
        CRDTFugueTextHandler(writer.client.document, handlerId).insert(0, text);
        await waitUntil(
          () => writer.client.lastKnownSeq > 0,
          reason: 'the relay acks the text',
        );

        // Each fragment takes 5 ms: the welcome takes longer than 100 ms.
        final received = <List<int>>[];
        final late = await setupClient(
          documentId: roomId,
          received: received,
          sendDelay: const Duration(milliseconds: 5),
          handshakeTimeout: const Duration(milliseconds: 100),
        );

        expect(received.fragments.length, greaterThan(20));
        expect(late.connector.links, hasLength(1));
        expect(
          CRDTFugueTextHandler(late.client.document, handlerId).value,
          text,
        );
      });

      test('a welcome over the client maxMessageSize stops the client',
          () async {
        await startServer(maxFrameSize: 2048);
        final writer = await setupClient(documentId: roomId);
        CRDTFugueTextHandler(writer.client.document, handlerId)
            .insert(0, 'x' * 5000);
        await waitUntil(
          () => writer.client.lastKnownSeq > 0,
          reason: 'the relay acks the text',
        );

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
        // Reconnects come every 10 to 40 ms: none downloads it again.
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(late.connector.links, hasLength(1));
        expect(late.connector.lastLink.local.isConnected, isFalse);
      });

      test('pending changes larger than maxMessageSize go in several pushes',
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

        await waitUntil(
          () => readerText.value == offlineText.value,
          reason: 'the reader gets the pending changes',
        );
        expect(
          sent.messages(codec).whereType<RelayPushMessage>(),
          hasLength(2),
        );
      });
    });

    test('rooms are isolated on a multi-room server', () async {
      await startServer();

      final setupA1 = await setupClient(documentId: 'room-a');
      final setupA2 = await setupClient(documentId: 'room-a');
      final setupB1 = await setupClient(documentId: 'room-b');
      final handlerA1 =
          CRDTFugueTextHandler(setupA1.client.document, handlerId);
      final handlerA2 =
          CRDTFugueTextHandler(setupA2.client.document, handlerId);
      final handlerB1 =
          CRDTFugueTextHandler(setupB1.client.document, handlerId);

      handlerA1.insert(0, 'alpha');
      handlerB1.insert(0, 'beta');

      await waitUntil(
        () => handlerA2.value == 'alpha' && handlerB1.value == 'beta',
        reason: 'each room must converge independently',
      );
      expect(handlerB1.value, 'beta');
      expect(handlerA2.value, 'alpha');

      expect(await store.roomIds, {'room-a', 'room-b'});
      expect(await store.logLength('room-b'), greaterThan(0));
    });
  });
}
