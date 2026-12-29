// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_persistence/crdt_lf_persistence.dart';
import 'package:crdt_lf_sync/relay_client.dart';
import 'package:crdt_lf_sync/relay_server.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:persistence_conformance/persistence_conformance.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../utils/in_memory_transport.dart';
import '../utils/original_fault.dart';
import '../utils/slow_calls.dart';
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
      int? maxFrameSize,
      int? maxMessageSize,
    }) async {
      server = time.run(
        () => RelaySessionHost(
          store: store,
          compaction: compaction,
          messageCodec: codec,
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
      CRDTDocument? restored,
      List<List<int>>? sent,
      List<List<int>>? received,
      Duration? sendDelay,
      Duration? pingInterval,
      Duration? handshakeTimeout,
      int? maxMessageSize,
    }) async {
      final connector = InMemoryConnector(
        accept: (connection) => server.acceptConnection(connection),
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
          pingInterval: pingInterval,
          handshakeTimeout: handshakeTimeout,
          maxMessageSize: maxMessageSize,
        );
      });
      clients.add(client);

      expect(await time.complete(client.connect), isTrue);

      return _ClientSetup(client, connector);
    }

    /// Cuts the connection of [setup], and keeps the relay unreachable.
    Future<void> goOffline(_ClientSetup setup) async {
      await time.complete(setup.connector.goOffline);
      expect(setup.client.connectionStatusValue, ConnectionStatus.reconnecting);
    }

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

    roomTest(
        'an author that edits, closes, reopens and edits reaches the other',
        () async {
      await startServer();
      final storage = InMemoryDocumentStorage(roomId);
      Future<
          (
            TransportRelayClient,
            CRDTFugueTextHandler,
            CRDTDocumentPersistence
          )> open() async {
        final document = CRDTDocument(documentId: roomId);
        final persistence = await time.complete(
          () => CRDTDocumentPersistence.open(document, storage),
        );
        final setup = await setupClient(documentId: roomId, restored: document);
        return (
          setup.client,
          CRDTFugueTextHandler(document, handlerId),
          persistence,
        );
      }

      final reader = await setupClient(documentId: roomId);
      final readerText =
          CRDTFugueTextHandler(reader.client.document, handlerId);

      for (final (at, word) in [(0, 'one'), (3, ' two'), (7, ' three')]) {
        final (client, text, persistence) = await open();
        time
          ..run(() => text.insert(at, word))
          ..run(client.dispose);
        await time.complete(persistence.dispose);
      }
      final (_, _, last) = await open();
      await time.complete(last.dispose);

      expect(readerText.value, 'one two three');
      expect(reader.client.lastFault, isNull);
    });

    group('changes that only the snapshot of a client holds', () {
      ConnectionStatus statusOf(_ClientSetup setup) =>
          setup.client.connectionStatusValue;

      CRDTFugueTextHandler textOf(_ClientSetup setup) {
        final document = setup.client.document;
        final known = document.registeredHandlers[handlerId];
        return known as CRDTFugueTextHandler? ??
            CRDTFugueTextHandler(document, handlerId);
      }

      roomTest('are not those of an offline edit that waits to go', () async {
        await startServer();
        final reader = await setupClient(documentId: roomId);
        final writer = await setupClient(documentId: roomId);
        await goOffline(writer);
        time.run(() => textOf(writer).insert(0, 'offline'));
        await time.flush();
        time.run(writer.client.document.takeSnapshot);

        writer.connector.reachable = true;
        await time.elapse(reconnectDelay * 4);
        time.run(() => textOf(writer).insert(7, '!'));
        await time.flush();

        expect(statusOf(writer), ConnectionStatus.connected);
        expect(writer.client.lastFault!.kind, SyncFaultKind.connection);
        expect(textOf(reader).value, 'offline!');
      });

      roomTest('come back with a client that has the history', () async {
        const pushLimit = 2048;
        await startServer(
          compaction: RelayCompactionCoordinator(logCompactThreshold: 3),
        );
        final writer =
            await setupClient(documentId: roomId, maxMessageSize: pushLimit);
        final text = textOf(writer);
        for (var i = 0; i < 6; i++) {
          time.run(() => text.insert(0, '$i' * 100));
          await time.flush();
        }
        final late = await setupClient(documentId: roomId);
        time.run(() => textOf(late).insert(0, 'late'));
        await time.flush();
        expect(late.client.document.exportChanges().length, lessThan(7));

        await goOffline(writer);
        await goOffline(late);
        await time.complete(server.dispose);
        final slow = store = SlowStore();
        await startServer();

        late.connector.reachable = true;
        await time.elapse(reconnectDelay * 4);
        time.run(() => textOf(late).insert(0, 'more'));
        await time.flush();
        expect(statusOf(late), ConnectionStatus.error);
        expect(await slow.lastSeq(roomId), 0);
        final faults = <SyncFault>[];
        late.client.faults.listen(faults.add);

        // The first state asked for is read between two pushes.
        final secondPush = Completer<void>();
        var pushes = 0;
        var reads = 0;
        slow.after[StoreCall.append] = () {
          pushes++;
          if (pushes == 2) {
            secondPush.complete();
          }
        };
        slow.after[StoreCall.readLog] = () {
          reads++;
          return reads == 2 ? secondPush.future : null;
        };
        writer.connector.reachable = true;
        await time.elapse(reconnectDelay * 4);

        expect(pushes, greaterThan(1));
        expect(reads, greaterThan(1));
        expect(statusOf(late), ConnectionStatus.connected);
        expect(statusOf(writer), ConnectionStatus.connected);
        expect(faults, isEmpty);
        expect(textOf(late).value, startsWith('morelate5'));
        expect(textOf(writer).value, textOf(late).value);
        final joiner = await setupClient(documentId: roomId);
        expect(textOf(joiner).value, textOf(late).value);
      });

      roomTest('never come from a compaction before the changes went',
          () async {
        final slow = store = SlowStore();
        await startServer(
          compaction: RelayCompactionCoordinator(logCompactThreshold: 1),
        );
        final reader = await setupClient(documentId: roomId);
        time.run(() => textOf(reader).insert(0, 'a'));
        await time.flush();
        await goOffline(reader);
        time.run(() => textOf(reader).insert(1, 'b'));
        await time.flush();

        final storage = InMemoryDocumentStorage(roomId);
        Future<_ClientSetup> open({required String write}) async {
          final document = CRDTDocument(documentId: roomId);
          final persistence = await time.complete(
            () => CRDTDocumentPersistence.open(document, storage),
          );
          CRDTFugueTextHandler(document, handlerId).insert(0, write);
          final setup =
              await setupClient(documentId: roomId, restored: document);
          await time.flush();
          time.run(setup.client.dispose);
          await time.complete(persistence.dispose);
          return setup;
        }

        await slow.append(roomId, [
          for (final change in reader.client.document.exportChanges())
            base64Encode(change.toBytes()),
        ]);
        // Nothing of the first session is saved.
        for (final call in [StoreCall.append, StoreCall.saveSnapshot]) {
          SlowCalls.once(slow.before, call, OriginalFault().raise);
        }
        await open(write: 'first ');
        await open(write: 'second ');

        reader.connector.reachable = true;
        await time.elapse(reconnectDelay * 4);
        expect(textOf(reader).value, contains('first '));
        expect(textOf(reader).value, contains('second '));
      });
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
        SlowCalls.once(slow.after, StoreCall.append, () => gate.future);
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
        SlowCalls.once(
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

      slowTest('a state asked for before the ack sends no edit twice',
          () async {
        final gate = Completer<void>();
        SlowCalls.once(slow.after, StoreCall.append, () => gate.future);
        time.run(() => text.insert(0, 'x'));
        await time.flush();

        await time.complete(writer.client.requestSync);
        await time.flush();
        time.run(gate.complete);
        await time.flush();

        expect(await slow.logLength(roomId), 1);
        expect(writer.client.pendingChangesCount, 0);
      });

      slowTest('edits saved twice do not stop who joins later', () async {
        final gate = Completer<void>();
        await goOffline(writer);
        time.run(() {
          text
            ..insert(0, 'x')
            ..insert(1, 'y');
        });
        SlowCalls.once(slow.after, StoreCall.append, () => gate.future);
        writer.connector.reachable = true;
        await time.elapse(reconnectDelay * 4);
        await goOffline(writer);
        writer.connector.reachable = true;
        await time.elapse(reconnectDelay * 4);
        time.run(gate.complete);
        await time.flush();
        expect(await slow.logLength(roomId), 4);

        final late = await setupClient(documentId: roomId);

        expect(late.client.connectionStatusValue, ConnectionStatus.connected);
        expect(
          CRDTFugueTextHandler(late.client.document, handlerId).value,
          'xy',
        );
      });

      slowTest('a compaction during a join leaves nothing out', () async {
        time.run(() => text.insert(0, 'abc'));
        await time.flush();
        final snapshot = base64Encode(
          writer.client.document.takeSnapshot(pruneHistory: false).toBytes(),
        );
        SlowCalls.once(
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

    roomTest('a stopped client goes on when a snapshot merges again', () async {
      await startServer(
        compaction: RelayCompactionCoordinator(logCompactThreshold: 0),
      );
      final restored = CRDTDocument(documentId: roomId);
      final restoredText = CRDTFugueTextHandler(restored, handlerId)
        ..insert(0, 'abc');
      final history = restored.exportChanges();
      restored.takeSnapshot();
      final other = await setupClient(documentId: roomId);
      final text = CRDTFugueTextHandler(other.client.document, handlerId)
        ..insert(0, 'x');
      await time.flush();
      expect(await store.getSnapshot(roomId), isNotNull);

      final sent = <List<int>>[];
      final stopped =
          await setupClient(documentId: roomId, restored: restored, sent: sent);
      expect(stopped.client.connectionStatusValue, ConnectionStatus.error);

      final keeper = CRDTDocument(documentId: roomId)..importChanges(history);
      await setupClient(documentId: roomId, restored: keeper);
      await time.flush();
      text.insert(0, 'y');
      await time.flush();

      expect(stopped.client.connectionStatusValue, ConnectionStatus.connected);
      expect(
        restoredText.value.split(''),
        unorderedEquals(['a', 'b', 'c', 'x', 'y']),
      );
      expect(
        sent.messages(codec).whereType<RelayStateRequestMessage>(),
        hasLength(lessThanOrEqualTo(2)),
      );
    });

    group('large messages', () {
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
  });
}
