// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_server.dart';
import 'package:test/test.dart';

import '../../utils/fake_connection.dart';
import '../../utils/original_fault.dart';
import '../../utils/scripted_connector.dart';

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

    setUp(() {
      registry = InMemoryCRDTServerRegistry();
      host = CentralSessionHost(serverRegistry: registry);
      events = [];
      host.serverEvents.listen(events.add);
    });

    tearDown(() async {
      await host.dispose();
      await registry.clear();
    });

    /// Applies a single change so the registry document has a non-empty
    /// state, and returns the resulting server version vector.
    Future<VersionVector> seedServerChange(String documentId) async {
      final authorDoc = CRDTDocument(peerId: PeerId.generate());
      CRDTListHandler<String>(
        authorDoc,
        'list',
        handlerType: 'CRDTListHandler<String>',
      ).insert(0, 'a');
      final change = authorDoc.exportChanges().first;
      await registry.applyChange(documentId, change);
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
      final documentId = PeerId.generate().id;
      await registry.addDocument(documentId);
      final serverVersion = await seedServerChange(documentId);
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
      final documentId = PeerId.generate().id;
      await registry.addDocument(documentId);
      final serverVersion = await seedServerChange(documentId);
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
      final documentId = PeerId.generate().id;
      await registry.addDocument(documentId);
      final serverVersion = await seedServerChange(documentId);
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

    test(
      'should broadcast to healthy clients even when one client send fails',
      () async {
        final documentId = PeerId.generate().id;
        await registry.addDocument(documentId);
        await host.start();

        // Build a change to broadcast.
        final clientDoc = CRDTDocument(peerId: PeerId.generate());
        CRDTListHandler<String>(
          clientDoc,
          'list',
          handlerType: 'CRDTListHandler<String>',
        ).insert(0, 'Hi');
        final change = clientDoc.exportChanges().first;

        final failing = await addClient(documentId);
        final healthy = [
          await addClient(documentId),
          await addClient(documentId),
        ];

        // Make the first session's connection fail on every send.
        failing.sendFault = OriginalFault();

        // Regression: a failing first client used to abort the whole
        // broadcast, so the healthy clients never received the message.
        await expectLater(
          host.broadcastMessage(
            CentralMessage.change(documentId: documentId, change: change),
          ),
          completes,
        );
        await Future<void>.delayed(Duration.zero);

        // The two healthy clients each received the broadcast.
        for (final connection in healthy) {
          expect(
            connection.sent.map(wireCodec.decode).whereType<ChangeMessage>(),
            hasLength(1),
          );
        }
      },
    );

    test('sends each snapshot a document takes to its clients', () async {
      final documentId = PeerId.generate().id;
      await registry.addDocument(documentId);
      await seedServerChange(documentId);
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
      await seedServerChange(documentId);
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
      host = CentralSessionHost(serverRegistry: registry);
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
