// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/relay_server.dart';
import 'package:test/test.dart';

import '../../utils/fake_connection.dart';
import '../../utils/original_fault.dart';
import '../../utils/scripted_connector.dart';
import '../../utils/slow_store.dart';

/// The relay host, driven entirely through `acceptConnection`.
///
/// No `HttpServer` and no upgrade: this is the relay protocol as an embedder
/// (Dart Frog, shelf, a worker) sees it.
void main() {
  group('RelaySessionHost', () {
    const roomId = 'room-1';

    late InMemoryRelayStore store;
    late RelaySessionHost host;
    late List<ServerEvent> events;

    setUp(() {
      store = InMemoryRelayStore();
      host = RelaySessionHost(store: store);
      events = [];
      host.serverEvents.listen(events.add);
    });

    tearDown(() => host.dispose());

    List<Message> decodeAll(FakeTransportConnection connection) {
      return connection.sent.map(wireCodec.decode).nonNulls.toList();
    }

    Future<ServerEvent> next(ServerEventType type) =>
        host.serverEvents.firstWhere((event) => event.type == type);

    Future<FakeTransportConnection> join(String documentId) async {
      final connection = FakeTransportConnection();
      host.acceptConnection(connection);

      final joined = next(ServerEventType.clientHandshake);
      connection.receive(
        wireCodec.encode(
          RelayHelloMessage(
            documentId: documentId,
            author: PeerId.generate(),
          ),
        )!,
      );
      await joined;
      return connection;
    }

    test('answers a hello with a welcome carrying the session id', () async {
      await host.start();

      final connection = await join(roomId);

      final welcome = decodeAll(connection).single as RelayWelcomeMessage;
      expect(welcome.documentId, roomId);
      expect(welcome.sessionId, isNotEmpty);
      expect(welcome.changes, isEmpty);
      expect(welcome.seq, 0);
      expect(
        events.map((e) => e.type),
        containsAllInOrder([
          ServerEventType.clientConnected,
          ServerEventType.clientHandshake,
        ]),
      );
    });

    const push = RelayPushMessage(documentId: roomId, changes: ['blob-a']);

    test('acks a push and rebroadcasts it to the rest of the room alone',
        () async {
      await host.start();

      final author = await join(roomId);
      final listener = await join(roomId);
      final outsider = await join('room-2');

      final answered = Future.wait([author.sends.first, listener.sends.first]);
      author.receive(wireCodec.encode(push)!);
      await answered;
      // Nothing else goes out.
      await pumpEventQueue();

      final ack = decodeAll(author).whereType<RelayAckMessage>().single;
      expect(ack.seq, 1);
      expect(ack.count, 1);

      final relayed =
          decodeAll(listener).whereType<RelayChangesMessage>().single;
      expect(relayed.changes, ['blob-a']);
      expect(relayed.seq, 1);

      // The pusher does not get its own blobs back.
      expect(decodeAll(author).whereType<RelayChangesMessage>(), isEmpty);
      expect(decodeAll(outsider), [isA<RelayWelcomeMessage>()]);

      // And the blob is in the log, which is what a late joiner will read.
      expect(await store.logLength(roomId), 1);
    });

    test('tells that a snapshot was stored', () async {
      await host.start();

      final connection = await join(roomId);
      final acked = connection.sends.first;
      connection.receive(wireCodec.encode(push)!);
      await acked;

      final stored = next(ServerEventType.snapshotCreated);
      connection.receive(
        wireCodec.encode(
          const RelaySnapshotUploadMessage(
            documentId: roomId,
            snapshot: 'snap',
            upToSeq: 1,
          ),
        )!,
      );

      expect((await stored).data, containsPair('upToSeq', 1));
    });

    group('with a store that takes time,', () {
      late SlowStore slow;

      setUp(() async {
        slow = SlowStore();
        host = RelaySessionHost(store: slow);
        events = [];
        host.serverEvents.listen(events.add);
        await host.start();
      });

      Iterable<RelayChangesMessage> changesOf(
        FakeTransportConnection connection,
      ) =>
          decodeAll(connection).whereType<RelayChangesMessage>();

      test('a push saved after its client left reaches the others', () async {
        final author = await join(roomId);
        final listener = await join(roomId);
        final gate = Completer<void>();
        slow.after[StoreCall.append] = () => gate.future;
        author.receive(wireCodec.encode(push)!);
        await author.peerCloses();
        await pumpEventQueue();
        expect(changesOf(listener), isEmpty);

        final relayed = listener.sends.first;
        gate.complete();
        await relayed;
        await pumpEventQueue();

        expect(changesOf(listener).single.changes, ['blob-a']);
        expect(changesOf(author), isEmpty);
        expect(
          events.where((e) => e.type == ServerEventType.clientDisconnected),
          hasLength(1),
        );
      });

      test('a push whose ack fails reaches the others', () async {
        final author = await join(roomId);
        final listener = await join(roomId);
        final relayed = listener.sends.first;
        author
          ..sendFault = OriginalFault()
          ..receive(wireCodec.encode(push)!);
        await relayed;

        expect(changesOf(listener).single.changes, ['blob-a']);
      });

      final pending = <StoreCall, Message>{
        StoreCall.append: push,
        StoreCall.getSnapshot:
            const RelayStateRequestMessage(documentId: roomId),
        StoreCall.lastSeq: const RelaySnapshotUploadMessage(
          documentId: roomId,
          snapshot: 'snap',
          upToSeq: 0,
        ),
      };
      final ends = <String, Future<void> Function()>{
        'stop()': () => host.stop(),
        'dispose()': () => host.dispose(),
      };
      for (final MapEntry(key: call, value: message) in pending.entries) {
        for (final MapEntry(key: name, value: end) in ends.entries) {
          test('$name ends when ${call.name} never does', () async {
            final connection = await join(roomId);
            final reached = Completer<void>();
            slow.before[call] = () {
              reached.complete();
              return Completer<void>().future;
            };
            connection.receive(wireCodec.encode(message)!);
            await reached.future;

            await end();

            expect(connection.isClosed, isTrue);
          });
        }
      }

      test('a push saved after dispose() is silent', () async {
        final author = await join(roomId);
        final reached = Completer<void>();
        final gate = Completer<void>();
        slow.after[StoreCall.append] = () {
          reached.complete();
          return gate.future;
        };
        author.receive(wireCodec.encode(push)!);
        await reached.future;
        await host.dispose();
        events.clear();

        gate.complete();
        await pumpEventQueue();

        expect(events, isEmpty);
      });
    });

    test('exposes its store and compaction coordinator', () {
      final coordinator = RelayCompactionCoordinator();
      final configured = RelaySessionHost(
        store: store,
        compaction: coordinator,
      );

      expect(configured.store, same(store));
      expect(configured.compaction, same(coordinator));

      return configured.dispose();
    });
  });
}
