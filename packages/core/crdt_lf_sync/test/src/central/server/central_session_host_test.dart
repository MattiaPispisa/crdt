// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_lf_sync/central_server.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../utils/fake_connection.dart';
import '../../utils/in_memory_transport.dart';
import '../../utils/original_fault.dart';
import '../../utils/peer_ids.dart';
import '../../utils/scripted_connector.dart';
import '../../utils/slow_registry.dart';

/// The CRDT-aware host, driven entirely through `acceptConnection`.
///
/// No `HttpServer`, no upgrade, no `dart:io` — which is the point: it proves
/// the document protocol, snapshot alignment included, is transport-free and
/// can be embedded in someone else's server.
void main() {
  group('CentralSessionHost', () {
    late InMemoryCRDTServerRegistry registry;
    late CentralSessionHost host;
    late List<ServerEvent> events;

    void createHost({int? alignedCompactAfter}) {
      host = CentralSessionHost(
        serverRegistry: registry,
        alignedCompactAfter: alignedCompactAfter,
      );
      events = [];
      host.serverEvents.listen(events.add);
    }

    setUp(() {
      registry = InMemoryCRDTServerRegistry();
      createHost();
    });

    tearDown(() async {
      await host.dispose();
      await registry.clear();
    });

    /// Applies [count] changes of a new author to the registry document, and
    /// returns the resulting server version vector.
    Future<VersionVector> seedServerChanges(
      String documentId, {
      int count = 1,
    }) async {
      final authorDoc = CRDTDocument(peerId: PeerId.generate());
      final list = CRDTListHandler<String>(
        authorDoc,
        'list',
        handlerType: 'CRDTListHandler<String>',
      );
      for (var i = 0; i < count; i++) {
        list.insert(i, 'a');
      }
      for (final change in authorDoc.exportChanges()) {
        await registry.applyChange(documentId, change);
      }
      return (await registry.getDocument(documentId))!.getVersionVector();
    }

    /// Accepts a connection and completes the handshake on it.
    Future<FakeTransportConnection> addClient(
      String documentId, {
      VersionVector? versionVector,
    }) async {
      final connection = FakeTransportConnection();
      host.acceptConnection(connection);
      await Future<void>.delayed(Duration.zero);

      connection.receive(
        wireCodec.encode(
          HandshakeRequestMessage(
            author: PeerId.generate(),
            documentId: documentId,
            versionVector: versionVector ?? VersionVector({}),
          ),
        )!,
      );
      await Future<void>.delayed(Duration.zero);
      return connection;
    }

    test('completes a handshake over a plain TransportConnection', () async {
      final documentId = PeerId.generate().id;
      await registry.addDocument(documentId);
      await host.start();

      final connection = await addClient(documentId);

      final replies = connection.sent.map(wireCodec.decode).nonNulls.toList();
      expect(replies.single, isA<HandshakeResponseMessage>());
      expect(
        events.map((e) => e.type),
        containsAllInOrder([
          ServerEventType.started,
          ServerEventType.clientConnected,
          ServerEventType.clientHandshake,
        ]),
      );
    });

    test(
      'should tell the client it is out of sync on a causally-not-ready change',
      () async {
        final documentId = PeerId.generate().id;
        await registry.addDocument(documentId);
        await host.start();

        // Build two causally dependent changes; only the second is sent to the
        // server, whose document has neither — so it is not causally ready.
        final authorDoc = CRDTDocument(peerId: PeerId.generate());
        CRDTListHandler<String>(
          authorDoc,
          'list',
          handlerType: 'CRDTListHandler<String>',
        )
          ..insert(0, 'a')
          ..insert(1, 'b');
        final orphanChange = authorDoc.exportChanges()[1];

        final connection = await addClient(documentId);

        connection.receive(
          wireCodec.encode(
            ChangeMessage(change: orphanChange, documentId: documentId),
          )!,
        );
        await Future<void>.delayed(Duration.zero);

        // Regression: the registry used to swallow CausallyNotReadyException
        // and return false, so the server never emitted OUT_OF_SYNC and the
        // client never re-synced.
        final outOfSyncErrors = connection.sent
            .map(wireCodec.decode)
            .whereType<ErrorMessage>()
            .where((m) => m.code == CentralProtocol.errorOutOfSync)
            .toList();
        expect(outOfSyncErrors, hasLength(1));

        expect(
          events.where((e) => e.type == CentralServerEventType.clientOutOfSync),
          hasLength(1),
        );
      },
    );

    test('a document status request is reported', () async {
      final documentId = PeerId.generate().id;
      await registry.addDocument(documentId);
      final connection = await addClient(documentId);
      events.clear();

      connection.receive(
        wireCodec.encode(
          DocumentStatusRequestMessage(documentId: documentId),
        )!,
      );
      await pumpEventQueue();

      expect(
        events.map((event) => event.type),
        [CentralServerEventType.clientDocumentStatusCreated],
      );
    });

    test('snapshots and prunes once every client confirms the state', () async {
      createHost(alignedCompactAfter: 1);
      final documentId = PeerId.generate().id;
      await registry.addDocument(documentId);
      final serverVersion = await seedServerChanges(documentId, count: 2);
      await host.start();

      final first = await addClient(documentId);
      final second = await addClient(documentId);

      // Both handshook with an empty version vector: nobody is aligned yet.
      expect(await registry.getLatestSnapshot(documentId), isNull);

      for (final connection in [first, second]) {
        connection.receive(
          wireCodec.encode(
            PingMessage(
              documentId: documentId,
              timestamp: 0,
              versionVector: serverVersion,
            ),
          )!,
        );
        await Future<void>.delayed(Duration.zero);
      }

      expect(await registry.getLatestSnapshot(documentId), isA<Snapshot>());
      expect(
        events.where((e) => e.type == ServerEventType.snapshotCreated),
        hasLength(1),
      );
    });

    test('does not snapshot while a client is behind', () async {
      createHost(alignedCompactAfter: 1);
      final documentId = PeerId.generate().id;
      await registry.addDocument(documentId);
      final serverVersion = await seedServerChanges(documentId, count: 2);
      await host.start();

      final aligned = await addClient(documentId);
      final behind = await addClient(documentId);

      aligned.receive(
        wireCodec.encode(
          PingMessage(
            documentId: documentId,
            timestamp: 0,
            versionVector: serverVersion,
          ),
        )!,
      );
      behind.receive(
        wireCodec.encode(
          PingMessage(
            documentId: documentId,
            timestamp: 0,
            versionVector: VersionVector({}),
          ),
        )!,
      );
      await Future<void>.delayed(Duration.zero);

      expect(await registry.getLatestSnapshot(documentId), isNull);
      expect(
        events.where((e) => e.type == ServerEventType.snapshotCreated),
        isEmpty,
      );
    });

    test('takes no second snapshot of a state it already covers', () async {
      createHost(alignedCompactAfter: 1);
      final documentId = PeerId.generate().id;
      await registry.addDocument(documentId);
      final serverVersion = await seedServerChanges(documentId, count: 2);
      await host.start();
      final client = await addClient(documentId, versionVector: serverVersion);
      final snapshot = await registry.getLatestSnapshot(documentId);
      expect(snapshot, isA<Snapshot>());

      client.receive(
        wireCodec.encode(
          PingMessage(
            documentId: documentId,
            timestamp: 0,
            versionVector: serverVersion,
          ),
        )!,
      );
      await pumpEventQueue();
      await host.maybeTakeAlignedSnapshot(documentId);
      await pumpEventQueue();

      expect(await registry.getLatestSnapshot(documentId), same(snapshot));
      expect(
        events.where((e) => e.type == ServerEventType.snapshotCreated),
        hasLength(1),
      );
    });

    test('a stopped host takes no snapshot, however aligned the clients are',
        () async {
      final documentId = PeerId.generate().id;
      await registry.addDocument(documentId);
      final author = CRDTDocument(peerId: PeerId.generate());
      CRDTFugueTextHandler(author, 'text').insert(0, 'a');
      await host.start();
      // The client is ahead, so nothing is aligned until the change below.
      await addClient(documentId, versionVector: author.getVersionVector());
      await registry.applyChange(documentId, author.exportChanges().single);

      final stopping = host.stop();
      await host.maybeTakeAlignedSnapshot(documentId);
      await stopping;

      expect(await registry.getLatestSnapshot(documentId), isNull);
    });

    Iterable<ServerEvent> snapshotsTaken() =>
        events.where((e) => e.type == ServerEventType.snapshotCreated);

    void ping(FakeTransportConnection connection, VersionVector version) =>
        connection.receive(
          wireCodec.encode(
            PingMessage(
              documentId: 'doc',
              timestamp: 0,
              versionVector: version,
            ),
          )!,
        );

    test('snapshots again when only one of two authors has written', () async {
      await registry.addDocument('doc');
      final document = (await registry.getDocument('doc'))!;
      await host.start();
      final alice = CRDTDocument(peerId: testPeerId(1));
      final bob = CRDTDocument(peerId: testPeerId(2));
      final text = CRDTFugueTextHandler(alice, 'text')..insert(0, 'a');
      CRDTFugueTextHandler(bob, 'text').insert(0, 'b');
      final client = await addClient('doc');

      Future<void> align(List<Change> changes) async {
        for (final change in changes) {
          await registry.applyChange('doc', change);
        }
        ping(client, document.getVersionVector());
        await pumpEventQueue();
        await host.maybeTakeAlignedSnapshot('doc');
        await pumpEventQueue();
      }

      await align([...alice.exportChanges(), ...bob.exportChanges()]);
      final before = alice.getVersionVector();
      text.insert(1, 'a');
      await align(alice.exportChangesNewerThan(before));

      expect(document.exportChanges(), isEmpty);
      expect(snapshotsTaken(), hasLength(2));
    });

    test('takes no aligned snapshot on its own by default', () async {
      await registry.addDocument('doc');
      final version = await seedServerChanges('doc');
      await host.start();

      final client = await addClient('doc', versionVector: version);
      ping(client, version);
      await pumpEventQueue();

      expect(await registry.getLatestSnapshot('doc'), isNull);
      expect(snapshotsTaken(), isEmpty);
    });

    for (final (what, versionAtHandshake) in [
      ('handshake', true),
      ('ping', false),
    ]) {
      test('a $what snapshots only a log over alignedCompactAfter', () async {
        createHost(alignedCompactAfter: 2);
        await registry.addDocument('doc');
        await host.start();
        final document = (await registry.getDocument('doc'))!;

        Future<void> confirm() async {
          final version = document.getVersionVector();
          final client = await addClient(
            'doc',
            versionVector: versionAtHandshake ? version : null,
          );
          if (!versionAtHandshake) {
            ping(client, version);
          }
          await pumpEventQueue();
          await client.close();
          await pumpEventQueue();
        }

        await seedServerChanges('doc', count: 2);
        await confirm();
        expect(snapshotsTaken(), isEmpty);

        await seedServerChanges('doc');
        await confirm();
        expect(snapshotsTaken(), hasLength(1));
        expect(document.exportChanges(), isEmpty);

        await seedServerChanges('doc', count: 2);
        await confirm();
        expect(snapshotsTaken(), hasLength(1));
      });
    }

    test('a direct call ignores alignedCompactAfter', () async {
      createHost(alignedCompactAfter: 100);
      await registry.addDocument('doc');
      await host.start();
      final document = (await registry.getDocument('doc'))!;
      final client = await addClient('doc');
      final welcome = client.sent.map(wireCodec.decode).single;
      final sessionId = (welcome! as HandshakeResponseMessage).sessionId;

      for (final align in [
        () => host.maybeTakeAlignedSnapshot('doc'),
        () => host.maybeTakeAlignedSnapshotForSession(sessionId),
      ]) {
        ping(client, await seedServerChanges('doc'));
        await pumpEventQueue();
        expect(document.exportChanges(), hasLength(1));

        await align();
        expect(document.exportChanges(), isEmpty);
      }
    });

    test('an empty document gets no snapshot', () async {
      await registry.addDocument('doc');
      await host.start();
      await addClient('doc');

      await host.maybeTakeAlignedSnapshot('doc');

      expect(await registry.getLatestSnapshot('doc'), isNull);
    });

    test('refuses an alignedCompactAfter that is not positive', () {
      for (final value in [0, -1]) {
        expect(
          () => createHost(alignedCompactAfter: value),
          throwsA(
            isA<ArgumentError>()
                .having((e) => e.name, 'name', 'alignedCompactAfter')
                .having((e) => e.invalidValue, 'invalidValue', value),
          ),
        );
      }
    });

    test('a client keeps its undo across pings by default', () async {
      await inFakeTime(() async {
        await registry.addDocument('doc');
        final document = CRDTDocument(documentId: 'doc');
        final text = CRDTFugueTextHandler(document, 'text');
        final undo = CRDTUndoManager(document)..track(text);
        final client = TransportCentralClient(
          document: document,
          author: document.peerId,
          pingInterval: const Duration(seconds: 1),
          messageCodec: wireCodec,
          connector: InMemoryConnector(accept: host.acceptConnection),
        );
        await client.connect();
        text.insert(0, 'Hello');

        await Future<void>.delayed(const Duration(seconds: 5));
        expect(
          events.where((e) => e.type == ServerEventType.clientPingRequest),
          hasLength(greaterThan(2)),
        );
        undo.undo();
        await Future<void>.delayed(const Duration(seconds: 1));

        final served = (await registry.getDocument('doc'))!;
        expect(CRDTFugueTextHandler(served, 'text').value, isEmpty);
        await client.disconnect();
        client.dispose();
      });
    });

    test('rebroadcasts an applied change to the other clients', () async {
      final documentId = PeerId.generate();
      await registry.addDocument(documentId.id);
      await host.start();

      final author = await addClient(documentId.id);
      final listener = await addClient(documentId.id);

      final clientDoc = CRDTDocument(peerId: documentId);
      CRDTListHandler<String>(
        clientDoc,
        'list',
        handlerType: 'CRDTListHandler<String>',
      ).insert(0, 'Hello');
      final change = clientDoc.exportChanges().first;

      author.receive(
        wireCodec.encode(
          ChangeMessage(change: change, documentId: documentId.id),
        )!,
      );
      await Future<void>.delayed(Duration.zero);

      final relayed = listener.sent
          .map(wireCodec.decode)
          .nonNulls
          .whereType<ChangeMessage>()
          .toList();
      expect(relayed.single.change.id, change.id);

      // The author is excluded from its own broadcast.
      expect(
        author.sent.map(wireCodec.decode).nonNulls.whereType<ChangeMessage>(),
        isEmpty,
      );
    });

    group('with a slow registry', () {
      const documentId = 'doc';
      late SlowRegistry slow;
      late Change change;

      setUp(() async {
        await host.dispose();
        registry = slow = SlowRegistry();
        createHost();
        await registry.addDocument(documentId);
        await host.start();
        final author = CRDTDocument(peerId: PeerId.generate());
        CRDTFugueTextHandler(author, 'text').insert(0, 'x');
        change = author.exportChanges().single;
      });

      void sendChange(FakeTransportConnection connection) => connection.receive(
            wireCodec.encode(
              ChangeMessage(documentId: documentId, change: change),
            )!,
          );

      test('a change applied after its session ended reaches the others',
          () async {
        final author = await addClient(documentId);
        final listener = await addClient(documentId);
        listener.sent.clear();
        final gate = Completer<void>();
        slow.after[RegistryCall.applyChange] = () => gate.future;
        sendChange(author);
        await pumpEventQueue();
        await author.peerCloses();
        await pumpEventQueue();
        expect(
          events.map((e) => e.type),
          contains(ServerEventType.clientDisconnected),
        );

        gate.complete();
        await pumpEventQueue();

        final message = wireCodec.decode(listener.sent.single);
        expect((message! as ChangeMessage).change.id, change.id);
      });

      test('a change applied after dispose() is silent', () async {
        final author = await addClient(documentId);
        final gate = Completer<void>();
        slow.after[RegistryCall.applyChange] = () => gate.future;
        sendChange(author);
        await pumpEventQueue();
        await host.dispose();
        events.clear();

        gate.complete();
        await pumpEventQueue();

        expect(events, isEmpty);
      });

      final ends = <String, Future<void> Function()>{
        'stop()': () => host.stop(),
        'dispose()': () => host.dispose(),
      };
      for (final call in RegistryCall.values) {
        for (final MapEntry(key: name, value: end) in ends.entries) {
          test('$name ends when ${call.name} never does', () async {
            var reached = false;
            Future<void> never() {
              reached = true;
              return Completer<void>().future;
            }

            final FakeTransportConnection connection;
            if (call == RegistryCall.applyChange) {
              connection = await addClient(documentId);
              slow.before[call] = never;
              sendChange(connection);
            } else {
              slow.before[call] = never;
              connection = await addClient(documentId);
            }
            sendChange(connection);
            await pumpEventQueue();
            expect(reached, isTrue);

            await end();

            expect(connection.isClosed, isTrue);
          });
        }
      }
    });

    test('sends each snapshot a document takes to its clients', () async {
      final documentId = PeerId.generate().id;
      await registry.addDocument(documentId);
      await seedServerChanges(documentId);
      await host.start();
      final client = await addClient(documentId);

      (await registry.getDocument(documentId))!.takeSnapshot();
      await pumpEventQueue();

      final statuses = client.sent
          .map(wireCodec.decode)
          .nonNulls
          .whereType<DocumentStatusMessage>()
          .toList();
      expect(statuses.single.snapshot, isA<Snapshot>());
    });

    test('sends snapshots once started by its first connection', () async {
      final documentId = PeerId.generate().id;
      await registry.addDocument(documentId);
      await seedServerChanges(documentId);
      final client = await addClient(documentId);

      (await registry.getDocument(documentId))!.takeSnapshot();
      await pumpEventQueue();

      expect(
        client.sent.map(wireCodec.decode).whereType<DocumentStatusMessage>(),
        hasLength(1),
      );
    });

    test('dispose() closes the registry', () async {
      await registry.addDocument('doc');
      final document = (await registry.getDocument('doc'))!;
      await host.start();

      await host.dispose();

      expect(document.isDisposed, isTrue);
      expect(await registry.documentCount, 0);
    });
  });

  // An unhandled error in the zone fails each of these tests.
  group('CentralSessionHost faults', () {
    late OriginalFault fault;
    late _FaultyRegistry registry;
    late CentralSessionHost host;
    late List<ServerEvent> events;

    setUp(() async {
      fault = OriginalFault();
      registry = _FaultyRegistry();
      await registry.addDocument('doc');
      host = CentralSessionHost(
        serverRegistry: registry,
        alignedCompactAfter: 1,
      );
      events = [];
      host.serverEvents.listen(events.add);
      await host.start();
    });

    tearDown(() => host.dispose());

    List<ServerEvent> errors() => events.where((e) => e.type.isError).toList();

    test('a registry that fails on a ping is an event', () async {
      final connection = FakeTransportConnection();
      host.acceptConnection(connection);
      connection.receive(
        wireCodec.encode(
          HandshakeRequestMessage(
            author: PeerId.generate(),
            documentId: 'doc',
            versionVector: VersionVector({}),
          ),
        )!,
      );
      await pumpEventQueue();

      registry.getDocumentFault = fault;
      connection.receive(
        wireCodec.encode(Message.ping(documentId: 'doc', timestamp: 0))!,
      );
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
    });

    test('a snapshot that cannot be broadcast is an event', () async {
      registry.getDocumentFault = fault;

      registry.documents['doc']!.takeSnapshot();
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
    });

    test('a snapshot that fails after dispose is silent', () async {
      registry.documents['doc']!.takeSnapshot();
      final gate = registry.gate = Completer<void>();
      await pumpEventQueue();

      await host.dispose();
      registry.getDocumentFault = fault;
      gate.complete();
      await pumpEventQueue();

      expect(errors(), isEmpty);
    });

    test('an error of the snapshots stream is an event', () async {
      registry.failures.addError(fault.error, fault.stackTrace);
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
    });

    test('a registry that fails to close is an event', () async {
      registry.closeFault = fault;

      await host.dispose();
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
    });
  });
}

/// A registry that fails when told to.
class _FaultyRegistry extends InMemoryCRDTServerRegistry {
  _FaultyRegistry() : failures = StreamController<ServerSnapshot>.broadcast() {
    super.snapshots.listen(failures.add);
  }

  /// The snapshots, where a test adds an error.
  final StreamController<ServerSnapshot> failures;

  OriginalFault? getDocumentFault;
  OriginalFault? closeFault;

  /// When set, [getDocument] waits for it.
  Completer<void>? gate;

  @override
  Stream<ServerSnapshot> get snapshots => failures.stream;

  @override
  Future<CRDTDocument?> getDocument(String documentId) async {
    await gate?.future;
    getDocumentFault?.raise();
    return super.getDocument(documentId);
  }

  @override
  Future<void> close() async {
    await super.close();
    closeFault?.raise();
  }
}
