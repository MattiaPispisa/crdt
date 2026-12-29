// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_lf_sync/src/central/server/central_client_session.dart';
import 'package:crdt_lf_sync/src/central/server/central_session_host.dart';
import 'package:crdt_lf_sync/src/central/server/in_memory_server_registry.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../utils/failing_document.dart';
import '../../utils/fake_connection.dart';
import '../../utils/in_memory_transport.dart';
import '../../utils/list_of.dart';
import '../../utils/original_fault.dart';
import '../../utils/peer_ids.dart';
import '../../utils/scripted_connector.dart';
import '../../utils/server_plugin.dart';
import '../../utils/slow_calls.dart';
import '../../utils/slow_registry.dart';

void main() {
  group('CentralClientSession message handling', () {
    const documentId = 'doc';
    late InMemoryCRDTServerRegistry registry;
    late FakeTransportConnection connection;
    late CentralClientSession session;
    late List<SessionEvent> events;

    setUp(() {
      registry = InMemoryCRDTServerRegistry();
      connection = FakeTransportConnection();
      session = CentralClientSession(
        id: 'session-1',
        connection: connection,
        serverRegistry: registry,
      );
      events = [];
      session.events.listen(events.add);
    });

    tearDown(() => session.dispose());

    List<Message> decodeSent() =>
        connection.sent.map(wireCodec.decode).whereType<Message>().toList();

    /// The next event of [type] of the session.
    Future<SessionEvent> eventOf(SessionEventTypeValue type) =>
        session.events.firstWhere((event) => event.type == type);

    /// Delivers [data] and waits for the next frame the session sends.
    Future<void> exchange(List<int> data) async {
      final reply = connection.sends.first;
      connection.receive(data);
      await reply;
    }

    Future<void> handshake({
      VersionVector? versionVector,
      int protocolVersion = Protocol.protocolVersion,
      SyncCapabilities? capabilities,
      PeerId? author,
    }) async {
      await exchange(
        wireCodec.encode(
          HandshakeRequestMessage(
            author: author ?? PeerId.generate(),
            documentId: documentId,
            versionVector: versionVector ?? VersionVector({}),
            protocolVersion: protocolVersion,
            capabilities: capabilities,
          ),
        )!,
      );
    }

    test('responds with an error for a handshake on a missing document',
        () async {
      await handshake();

      final errors = decodeSent().whereType<ErrorMessage>().toList();
      expect(errors, hasLength(1));
      expect(errors.single.code, Protocol.errorDocumentNotFound);
    });

    /// Completes a handshake that the session accepts.
    Future<void> join() async {
      final completed = eventOf(CentralSessionEventType.handshakeCompleted);
      await handshake();
      await completed;
    }

    test('refuses a client that speaks another protocol version', () async {
      await registry.addDocument(documentId);
      final closed = eventOf(SessionEventType.disconnected);
      await handshake(protocolVersion: Protocol.protocolVersion + 1);
      await closed;

      final errors = decodeSent().whereType<ErrorMessage>().toList();
      expect(errors, hasLength(1));
      expect(errors.single.code, Protocol.errorUnsupportedProtocolVersion);
      // Refused before any state is served.
      expect(decodeSent().whereType<HandshakeResponseMessage>(), isEmpty);
      expect(session.isSubscribedTo(documentId), isFalse);
      expect(connection.isConnected, isFalse);
    });

    test('the version is checked before the document exists', () async {
      // A client on the wrong protocol learns that, not that the document is
      // missing: the version is the more useful answer, and the document
      // lookup can be skipped.
      await handshake(protocolVersion: Protocol.protocolVersion + 1);

      final errors = decodeSent().whereType<ErrorMessage>().toList();
      expect(errors.single.code, Protocol.errorUnsupportedProtocolVersion);
    });

    /// Fills the server document with real data: a list that was inserted
    /// into and then deleted from, so its changes carry two kinds.
    ///
    /// No handler and no factory is registered on the server document — the
    /// way a server that only stores and forwards holds one.
    Future<String> seedServerDocument() async {
      final author = CRDTDocument(peerId: PeerId.generate());
      final list = listOf(author)
        ..insert(0, 'x')
        ..delete(0, 1);

      final serverDocument = (await registry.getDocument(documentId))!
        ..importChanges(author.exportChanges());
      expect(serverDocument.registeredHandlers, isEmpty);

      return list.handlerType;
    }

    test('refuses a client missing an operation kind the document holds',
        () async {
      await registry.addDocument(documentId);
      final type = await seedServerDocument();
      final closed = eventOf(SessionEventType.disconnected);

      await handshake(
        capabilities: SyncCapabilities(
          DocumentCapabilities({
            type: const HandlerFormats(
              operationKinds: {OperationType.kindInsert},
            ),
          }),
        ),
      );
      await closed;

      final errors = decodeSent().whereType<ErrorMessage>().toList();
      expect(errors, hasLength(1));
      expect(errors.single.code, Protocol.errorUnsupportedClient);
      // The reason names the concrete kind, not just "not supported".
      expect(errors.single.message, contains(type));
      expect(
        errors.single.message,
        contains('kind ${OperationType.kindDelete}'),
      );
      expect(decodeSent().whereType<HandshakeResponseMessage>(), isEmpty);
      expect(connection.isConnected, isFalse);
    });

    test('accepts a client whose capabilities cover the document', () async {
      await registry.addDocument(documentId);
      final type = await seedServerDocument();

      await handshake(
        capabilities: SyncCapabilities(
          DocumentCapabilities({
            type: const HandlerFormats(
              operationKinds: {
                OperationType.kindInsert,
                OperationType.kindDelete,
              },
            ),
          }),
        ),
      );

      expect(decodeSent().whereType<HandshakeResponseMessage>(), hasLength(1));
      expect(decodeSent().whereType<ErrorMessage>(), isEmpty);
    });

    test('refuses a client whose complete claim leaves out a type in the data',
        () async {
      // "Complete" is the client saying it named every type it can read, so a
      // type it left out really is one it cannot read.
      await registry.addDocument(documentId);
      await seedServerDocument();

      await handshake(
        capabilities: SyncCapabilities(
          DocumentCapabilities({
            'SomeOtherHandler': const HandlerFormats(operationKinds: {0}),
          }),
          complete: true,
        ),
      );

      final errors = decodeSent().whereType<ErrorMessage>().toList();
      expect(errors, hasLength(1));
      expect(errors.single.code, Protocol.errorUnsupportedClient);
      expect(decodeSent().whereType<HandshakeResponseMessage>(), isEmpty);
    });

    test('accepts the same claim when it does not promise to be complete',
        () async {
      // The ordinary shape of an app: one handler open, connect, open another.
      // A derived claim is partial by construction, so silence about a type
      // cannot be read as "cannot read it" without locking out a good client.
      await registry.addDocument(documentId);
      await seedServerDocument();

      await handshake(
        capabilities: SyncCapabilities(
          DocumentCapabilities({
            'SomeOtherHandler': const HandlerFormats(operationKinds: {0}),
          }),
        ),
      );

      expect(decodeSent().whereType<HandshakeResponseMessage>(), hasLength(1));
      expect(decodeSent().whereType<ErrorMessage>(), isEmpty);
    });

    test('accepts a client whose description claims nothing', () async {
      // An empty description is not a claim: it means the handlers are not
      // open yet, which is the normal order for an app that connects first.
      // Refusing on it locks a working client out for good, and the latch
      // means it never recovers once the handler does open.
      await registry.addDocument(documentId);
      await seedServerDocument();

      await handshake(capabilities: SyncCapabilities(DocumentCapabilities({})));

      expect(decodeSent().whereType<HandshakeResponseMessage>(), hasLength(1));
      expect(decodeSent().whereType<ErrorMessage>(), isEmpty);
    });

    test('accepts a client that declares no capabilities at all', () async {
      // Backward compatibility: a 0.8.x client sends no capabilities. With
      // nothing to compare there is nothing to refuse.
      await registry.addDocument(documentId);
      await seedServerDocument();

      await handshake();

      expect(decodeSent().whereType<HandshakeResponseMessage>(), hasLength(1));
      expect(decodeSent().whereType<ErrorMessage>(), isEmpty);
    });

    test('accepts every client while the document holds no data', () async {
      // Nothing to be unable to read yet, so even a complete claim is fine.
      await registry.addDocument(documentId);

      await handshake(
        capabilities: SyncCapabilities(
          DocumentCapabilities({
            'SomeOtherHandler': const HandlerFormats(operationKinds: {0}),
          }),
          complete: true,
        ),
      );

      expect(decodeSent().whereType<HandshakeResponseMessage>(), hasLength(1));
      expect(decodeSent().whereType<ErrorMessage>(), isEmpty);
    });

    test('emits an error for a change to an unsubscribed document', () async {
      await registry.addDocument(documentId);
      // No handshake -> not subscribed.
      final authorDoc = CRDTDocument(peerId: PeerId.generate());
      listOf(authorDoc).insert(0, 'x');
      final change = authorDoc.exportChanges().first;

      final failed = eventOf(SessionEventType.error);
      connection.receive(
        wireCodec.encode(
          ChangeMessage(change: change, documentId: documentId),
        )!,
      );

      expect(
        (await failed as SessionEventGeneric).message,
        startsWith('Client is not subscribed to document: $documentId'),
      );
      expect(
        events.where((e) => e.type == CentralSessionEventType.changeApplied),
        isEmpty,
      );
    });

    test('applies a change from a subscribed client and reports it', () async {
      await registry.addDocument(documentId);
      final serverList = listOf((await registry.getDocument(documentId))!);
      await join();

      final author = CRDTDocument(peerId: PeerId.generate());
      listOf(author).insert(0, 'x');
      final change = author.exportChanges().single;
      final done = eventOf(CentralSessionEventType.changeApplied);
      connection.receive(
        wireCodec.encode(
          ChangeMessage(change: change, documentId: documentId),
        )!,
      );
      await done;

      expect(serverList.value, ['x']);
      final applied =
          events.whereType<CentralSessionEventChangeApplied>().single;
      expect(applied.documentId, documentId);
      expect(applied.change.id, change.id);
    });

    test('a batch goes on past a change it cannot apply', () async {
      await registry.addDocument(documentId);
      final serverList = listOf((await registry.getDocument(documentId))!);
      await join();
      connection.sent.clear();

      Change lastChangeOf(List<String> values) {
        final author = CRDTDocument(peerId: PeerId.generate());
        final list = listOf(author);
        for (final value in values) {
          list.insert(list.value.length, value);
        }
        return author.exportChanges().last;
      }

      final first = lastChangeOf(['a']);
      // Its first change never arrives.
      final orphan = lastChangeOf(['missing', 'orphan']);
      final last = lastChangeOf(['b']);
      final done = session.events
          .where((e) => e.type == CentralSessionEventType.changeApplied)
          .take(2)
          .drain<void>();
      connection.receive(
        wireCodec.encode(
          ChangesMessage(
            changes: [first, orphan, last],
            documentId: documentId,
          ),
        )!,
      );
      await done;

      expect(
        events
            .whereType<CentralSessionEventChangeApplied>()
            .map((e) => e.change.id),
        [first.id, last.id],
      );
      expect(serverList.value, unorderedEquals(['a', 'b']));
      expect(
        (decodeSent().single as ErrorMessage).code,
        CentralProtocol.errorOutOfSync,
      );
    });

    test('a change for a document the server lost is an error', () async {
      await registry.addDocument(documentId);
      await join();
      connection.sent.clear();
      events.clear();
      await registry.removeDocument(documentId);

      final author = CRDTDocument(peerId: PeerId.generate());
      listOf(author).insert(0, 'x');
      final change = author.exportChanges().single;
      final failed = eventOf(SessionEventType.error);
      connection.receive(
        wireCodec.encode(
          ChangeMessage(change: change, documentId: documentId),
        )!,
      );
      await failed;

      final error = events.single as SessionEventGeneric;
      expect(error.type, SessionEventType.error);
      expect(error.message, startsWith('Document not found: $documentId'));
      expect(error.message, contains('${change.id}'));
      expect(error.error, isNull);
      expect(connection.sent, isEmpty);
    });

    group('the state it serves', () {
      late CRDTDocument serverDocument;
      late Snapshot snapshot;
      late Change known;
      late Change newer;
      late VersionVector clientVersion;

      // A snapshot, then a change the client has, then one it does not.
      setUp(() async {
        await registry.addDocument(documentId);
        serverDocument = (await registry.getDocument(documentId))!;
        final author = CRDTDocument(peerId: PeerId.generate());
        final list = listOf(author)..insert(0, 'a');
        await registry.applyChange(documentId, author.exportChanges().last);
        snapshot = await registry.createSnapshot(documentId);

        list.insert(1, 'b');
        known = author.exportChanges().last;
        await registry.applyChange(documentId, known);
        clientVersion = author.getVersionVector();

        list.insert(2, 'c');
        newer = author.exportChanges().last;
        await registry.applyChange(documentId, newer);
      });

      Future<DocumentStatusMessage> requestStatus(
        VersionVector? versionVector,
      ) async {
        await exchange(
          wireCodec.encode(
            DocumentStatusRequestMessage(
              documentId: documentId,
              versionVector: versionVector,
            ),
          )!,
        );
        return decodeSent().whereType<DocumentStatusMessage>().single;
      }

      test('on a handshake is the snapshot and the newer changes', () async {
        final author = PeerId.generate();
        final completed = eventOf(CentralSessionEventType.handshakeCompleted);
        await handshake(versionVector: clientVersion, author: author);

        expect((await completed as CentralSessionEventGeneric).data, {
          'documentId': documentId,
          'peerId': author.toString(),
        });
        expect(session.isSubscribedTo(documentId), isTrue);

        final response =
            decodeSent().whereType<HandshakeResponseMessage>().single;
        expect(response.snapshot?.id, snapshot.id);
        expect(response.changes?.map((c) => c.id), [newer.id]);
        expect(
          response.versionVector.toBytes(),
          serverDocument.getVersionVector().toBytes(),
        );
      });

      test('on a status request is the snapshot and the newer changes',
          () async {
        final created = eventOf(CentralSessionEventType.documentStatusCreated);
        final status = await requestStatus(clientVersion);

        await created;
        expect(session.isSubscribedTo(documentId), isTrue);
        expect(status.snapshot?.id, snapshot.id);
        expect(status.changes?.map((c) => c.id), [newer.id]);
        expect(
          status.versionVector.toBytes(),
          serverDocument.getVersionVector().toBytes(),
        );
      });

      test('on a status request with no version is every change', () async {
        final status = await requestStatus(null);

        expect(status.snapshot?.id, snapshot.id);
        expect(
          status.changes?.map((c) => c.id),
          unorderedEquals([known.id, newer.id]),
        );
      });
    });

    group('a change', () {
      late Change change;

      void receiveChange() => connection.receive(
            wireCodec.encode(
              ChangeMessage(change: change, documentId: documentId),
            )!,
          );

      /// Serves [document] with a new session.
      void serve(CRDTDocument document) {
        registry = InMemoryCRDTServerRegistry(
          documents: {documentId: document},
        );
        session.dispose();
        connection = FakeTransportConnection();
        session = CentralClientSession(
          id: 'session-1',
          connection: connection,
          serverRegistry: registry,
        );
        session.events.listen(events.add);
      }

      setUp(() {
        final author = CRDTDocument(peerId: PeerId.generate());
        listOf(author).insert(0, 'x');
        change = author.exportChanges().single;
      });

      test('already known emits no event', () async {
        await registry.addDocument(documentId);
        await join();
        final applied = eventOf(CentralSessionEventType.changeApplied);
        receiveChange();
        await applied;
        events.clear();

        receiveChange();
        // The answer comes after the change before it.
        await exchange(
          wireCodec.encode(
            const DocumentStatusRequestMessage(documentId: documentId),
          )!,
        );
        await pumpEventQueue();

        expect(
          events.map((e) => e.type),
          [CentralSessionEventType.documentStatusCreated],
        );
      });

      test('the registry fails on is an event with its cause', () async {
        final fault = OriginalFault();
        serve(FailingDocument(fault));
        await join();
        final failed = eventOf(SessionEventType.error);

        receiveChange();
        await failed;

        final error = events
            .whereType<SessionEventGeneric>()
            .singleWhere((e) => e.type == SessionEventType.error);
        expect(error, fault.isCarried);
        expect(error.message, contains('${change.id}'));
      });

      test('with a missing dependency asks for a re-sync', () async {
        serve(
          FailingDocument(
            OriginalFault(const MissingDependencyException('gap')),
          ),
        );
        await join();
        final asked = eventOf(CentralSessionEventType.clientOutOfSync);

        receiveChange();
        await asked;

        expect(
          decodeSent().whereType<ErrorMessage>().single.code,
          CentralProtocol.errorOutOfSync,
        );
        expect(
          events.map((e) => e.type),
          contains(CentralSessionEventType.clientOutOfSync),
        );
        expect(
          events.map((e) => e.type),
          isNot(contains(SessionEventType.error)),
        );
      });
    });

    group('with a slow registry', () {
      late SlowRegistry slow;
      late TestServerPlugin plugin;
      late List<Change> changes;
      late bool ended;

      // Three changes, each depends on the one before.
      setUp(() async {
        registry = slow = SlowRegistry();
        await registry.addDocument(documentId);
        session.dispose();
        connection = FakeTransportConnection();
        session = CentralClientSession(
          id: 'session-1',
          connection: connection,
          serverRegistry: registry,
          plugins: [plugin = TestServerPlugin('test')],
        );
        events = [];
        ended = false;
        session.events.listen(events.add, onDone: () => ended = true);
        final author = CRDTDocument(peerId: PeerId.generate());
        final list = listOf(author);
        for (final (i, value) in ['a', 'b', 'c'].indexed) {
          list.insert(i, value);
        }
        changes = author.exportChanges();
      });

      void receive(Message message) =>
          connection.receive(wireCodec.encode(message)!);

      ChangeMessage changeMessage(int index) =>
          ChangeMessage(documentId: documentId, change: changes[index]);

      Future<void> joinAndClear() async {
        await join();
        connection.sent.clear();
        events.clear();
      }

      /// Holds up the next [call], until the completer completes.
      Completer<void> holdUp(RegistryCall call) {
        final gate = Completer<void>();
        SlowCalls.once(slow.before, call, () => gate.future);
        return gate;
      }

      Iterable<OperationId> applied() => events
          .whereType<CentralSessionEventChangeApplied>()
          .map((e) => e.change.id);

      Iterable<OperationId> ids(Iterable<Change> changes) =>
          changes.map((change) => change.id);

      Iterable<SessionEvent> errors() =>
          events.where((e) => e.type == SessionEventType.error);

      test('a status request subscribes with no registration of plugins',
          () async {
        final created = session.events.firstWhere(
          (e) => e.type == CentralSessionEventType.documentStatusCreated,
        );

        receive(const DocumentStatusRequestMessage(documentId: documentId));
        await created;

        expect(session.isSubscribedTo(documentId), isTrue);
        expect(plugin.calls, contains('onMessage'));
        expect(plugin.calls, isNot(contains('onDocumentRegistered')));
      });

      test('applies the changes in the order they arrive', () async {
        await joinAndClear();

        receive(
          ChangesMessage(
            documentId: documentId,
            changes: changes.sublist(0, 2),
          ),
        );
        receive(changeMessage(2));
        await pumpEventQueue();

        expect(applied(), ids(changes));
        expect(connection.sent, isEmpty);
      });

      test('a state asked for after a change holds the change', () async {
        await joinAndClear();
        final gate = holdUp(RegistryCall.applyChange);
        receive(changeMessage(0));
        receive(const DocumentStatusRequestMessage(documentId: documentId));
        await pumpEventQueue();
        expect(connection.sent, isEmpty);

        gate.complete();
        await pumpEventQueue();

        final status = decodeSent().single as DocumentStatusMessage;
        expect(status.changes?.map((c) => c.id), [changes.first.id]);
      });

      test('a ping and a plugin do not wait for the changes', () async {
        await joinAndClear();
        final gate = holdUp(RegistryCall.applyChange);
        receive(changeMessage(0));
        await pumpEventQueue();
        plugin.calls.clear();

        receive(changeMessage(1));
        receive(Message.ping(documentId: documentId, timestamp: 7));
        await pumpEventQueue();

        expect(decodeSent().single, isA<PongMessage>());
        expect(plugin.calls, ['onMessage', 'onMessage']);
        expect(applied(), isEmpty);

        gate.complete();
        await pumpEventQueue();
        expect(applied(), ids(changes.take(2)));
      });

      test('a message that fails does not stop the next ones', () async {
        await joinAndClear();
        final fault = OriginalFault();
        SlowCalls.once(slow.before, RegistryCall.hasDocument, fault.raise);

        receive(const DocumentStatusRequestMessage(documentId: documentId));
        receive(changeMessage(0));
        await pumpEventQueue();

        expect(errors().single, fault.isCarried);
        expect(applied(), [changes.first.id]);
      });

      test('a reply the client never takes does not hold up its changes',
          () async {
        await joinAndClear();
        connection.gate = Completer<void>();

        receive(const DocumentStatusRequestMessage(documentId: documentId));
        receive(changeMessage(0));
        await pumpEventQueue();

        expect(decodeSent().single, isA<DocumentStatusMessage>());
        expect(applied(), [changes.first.id]);
      });

      test('a reply that cannot be sent does not stop the batch', () async {
        await joinAndClear();
        final fault = connection.sendFault = OriginalFault();
        final other = CRDTDocument(peerId: PeerId.generate());
        listOf(other).insert(0, 'x');
        final last = other.exportChanges().single;

        receive(
          ChangesMessage(documentId: documentId, changes: [changes[1], last]),
        );
        await pumpEventQueue();

        expect(connection.isClosed, isTrue);
        expect(applied(), [last.id]);
        expect(errors().single, fault.isCarried);
      });

      final ends = <String, void Function()>{
        'closed': () => session.close(),
        'disposed': () => session.dispose(),
      };
      for (final MapEntry(key: name, value: end) in ends.entries) {
        test('the changes of a session that is $name are applied, the rest not',
            () async {
          await joinAndClear();
          final gate = holdUp(RegistryCall.applyChange);
          receive(changeMessage(0));
          receive(const DocumentStatusRequestMessage(documentId: documentId));
          receive(
            HandshakeRequestMessage(
              author: PeerId.generate(),
              documentId: documentId,
              versionVector: VersionVector({}),
            ),
          );
          receive(changeMessage(1));
          await pumpEventQueue();
          plugin.calls.clear();
          end();
          await pumpEventQueue();
          expect(ended, isFalse);
          var lookups = 0;
          slow.before[RegistryCall.hasDocument] = () => lookups++;

          gate.complete();
          await pumpEventQueue();

          expect(applied(), ids(changes.take(2)));
          expect(
            events.map((e) => e.type),
            [
              SessionEventType.disconnected,
              CentralSessionEventType.changeApplied,
              CentralSessionEventType.changeApplied,
            ],
          );
          // Only the last change.
          expect(lookups, 1);
          expect(plugin.calls, isNot(contains('onDocumentRegistered')));
          expect(connection.sent, isEmpty);
          expect(ended, name == 'disposed');
        });
      }

      test('a change out of order after the end is only an event', () async {
        await joinAndClear();
        final gate = holdUp(RegistryCall.applyChange);
        receive(changeMessage(1));
        await pumpEventQueue();
        await session.close();
        events.clear();

        gate.complete();
        await pumpEventQueue();

        expect(events.single.type, CentralSessionEventType.clientOutOfSync);
        expect(connection.sent, isEmpty);
      });

      final requests = <String, Message>{
        'handshake': HandshakeRequestMessage(
          author: PeerId.generate(),
          documentId: documentId,
          versionVector: VersionVector({}),
        ),
        'status request':
            const DocumentStatusRequestMessage(documentId: documentId),
      };
      for (final MapEntry(key: name, value: request) in requests.entries) {
        test('a $name gets an answer when its document goes meanwhile',
            () async {
          SlowCalls.once(
            slow.after,
            RegistryCall.hasDocument,
            () => slow.removeDocument(documentId),
          );

          receive(request);
          await pumpEventQueue();

          final error = decodeSent().single as ErrorMessage;
          expect(error.code, Protocol.errorDocumentNotFound);
          expect(error.documentId, documentId);
          expect(session.isSubscribedTo(documentId), isFalse);
          expect(events.where((e) => e is! SessionEventGeneric), isEmpty);
        });

        for (final call in [
          RegistryCall.getDocument,
          RegistryCall.getLatestSnapshot,
        ]) {
          test('a $name stops when its session ends in ${call.name}', () async {
            final gate = holdUp(call);
            receive(request);
            await pumpEventQueue();
            await session.close();
            events.clear();
            plugin.calls.clear();

            gate.complete();
            await pumpEventQueue();

            expect(events, isEmpty);
            expect(plugin.calls, isEmpty);
            expect(
              session.isSubscribedTo(documentId),
              call == RegistryCall.getLatestSnapshot,
            );
          });
        }
      }
    });

    test('errors on a document status request for a missing document',
        () async {
      final failed = eventOf(SessionEventType.error);
      await exchange(
        wireCodec.encode(
          const DocumentStatusRequestMessage(documentId: documentId),
        )!,
      );

      final errors = decodeSent().whereType<ErrorMessage>().toList();
      expect(errors, hasLength(1));
      expect(errors.single.code, Protocol.errorDocumentNotFound);
      expect(
        (await failed as SessionEventGeneric).message,
        startsWith('Document not found: $documentId'),
      );
    });

    test('replies to a ping with a pong and records the version vector',
        () async {
      final doc = CRDTDocument(peerId: PeerId.generate());
      listOf(doc).insert(0, 'x');
      final vv = doc.getVersionVector();

      final received = eventOf(SessionEventType.pingReceived);
      connection.receive(
        wireCodec.encode(
          PingMessage(documentId: documentId, timestamp: 7, versionVector: vv),
        )!,
      );
      await received;

      final pongs = decodeSent().whereType<PongMessage>().toList();
      expect(pongs, hasLength(1));
      expect(pongs.single.originalTimestamp, 7);
      expect(
        events.where((e) => e.type == SessionEventType.pingReceived),
        hasLength(1),
      );
      expect(session.lastKnownVersionVector?.toBytes(), vv.toBytes());
    });

    test('answers a handshake whose capabilities cannot be read', () async {
      // The whole point of the check is to tell peers apart, so a capability
      // block this build cannot parse deserves an answer. It used to throw
      // inside the codec, be logged, and leave the client waiting on a reply
      // that never came.
      await registry.addDocument(documentId);

      await exchange(
        utf8.encode(
          jsonEncode({
            'type': CentralMessageType.handshakeRequest.value,
            'documentId': documentId,
            'author': PeerId.generate().toString(),
            'versionVector': base64Encode(VersionVector({}).toBytes()),
            'capabilities': {'MockHandler': 'not an object'},
          }),
        ),
      );

      final errors = decodeSent().whereType<ErrorMessage>().toList();
      expect(errors, hasLength(1));
      expect(errors.single.code, Protocol.errorInvalidMessage);
      // The answer names no document: the frame did not decode, so the server
      // does not read one out of it. A client takes an error that names none.
      expect(errors.single.documentId, isEmpty);
      expect(decodeSent().whereType<HandshakeResponseMessage>(), isEmpty);
    });
  });

  group('CentralClientSession, when the registry fails,', () {
    const documentId = 'doc';
    const closeDelay = Duration(seconds: 10);
    late FakeTime time;
    late SlowRegistry registry;
    OperationId? refused;

    void failureTest(String description, Future<void> Function() body) {
      test(description, () {
        return fakeTime((fakeTime) async {
          time = fakeTime;
          refused = null;
          registry = _RefusingRegistry((id) => id == refused);
          await time.complete(() => registry.addDocument(documentId));
          await body();
          await time.flush();
          expect(time.async.pendingTimers, isEmpty);
        });
      });
    }

    group('a client', () {
      late CentralSessionHost host;
      late int sent;

      CRDTDocument open(int id) =>
          CRDTDocument(documentId: documentId, peerId: testPeerId(id));

      Future<TransportCentralClient> join(CRDTDocument document) async {
        final client = TransportCentralClient(
          document: document,
          author: document.peerId,
          connector: InMemoryConnector(
            accept: host.acceptConnection,
            // An exchange without end needs time to go on.
            sendDelay: const Duration(milliseconds: 10),
            onLocalSend: (_) => sent++,
          ),
        );
        expect(await client.connect(), isTrue);
        return client;
      }

      void clientTest(String description, Future<void> Function() body) =>
          failureTest(description, () async {
            sent = 0;
            host = time.run(() => CentralSessionHost(serverRegistry: registry));
            await time.complete(host.start);
            await time.complete(body, limit: const Duration(minutes: 5));
            await time.complete(host.dispose);
          });

      clientTest('sends the change again, and it reaches everyone', () async {
        final writer = await join(open(1));
        final reader = await join(open(2));
        SlowCalls.once(
          registry.before,
          RegistryCall.applyChange,
          OriginalFault().raise,
        );

        listOf(writer.document).insert(0, 'a');
        await Future<void>.delayed(closeDelay * 2);

        expect(listOf(reader.document).value, ['a']);
        writer.dispose();
        reader.dispose();
      });

      clientTest('does not send without a pause what is always refused',
          () async {
        final writer = await join(open(1));
        final list = listOf(writer.document)..insert(0, 'a');
        refused = writer.document.exportChanges().single.id;
        // It depends on the one refused.
        list.insert(1, 'b');
        await Future<void>.delayed(const Duration(minutes: 1));

        expect(sent, lessThan(40));
        writer.dispose();
      });

      clientTest('that is stopped goes on after a state it could not get',
          () async {
        final stopped = open(1);
        listOf(stopped).insert(0, 'a');
        final keeper = open(2)..import(changes: stopped.exportChanges());
        stopped.takeSnapshot();
        final client = await join(stopped);
        await Future<void>.delayed(const Duration(seconds: 1));
        expect(client.connectionStatusValue, ConnectionStatus.error);
        // It asks for the state when the change comes back.
        SlowCalls.once(
          registry.after,
          RegistryCall.applyChange,
          () => SlowCalls.once(
            registry.before,
            RegistryCall.hasDocument,
            OriginalFault().raise,
          ),
        );

        final other = await join(keeper);
        await Future<void>.delayed(closeDelay * 2);

        expect(client.connectionStatusValue, ConnectionStatus.connected);
        client.dispose();
        other.dispose();
      });
    });

    for (final call in [
      RegistryCall.hasDocument,
      RegistryCall.getDocument,
      RegistryCall.applyChange,
    ]) {
      late FakeTransportConnection connection;
      late CentralClientSession session;
      late List<SessionEvent> events;

      void sessionTest(String description, Future<void> Function() body) =>
          failureTest('$description (${call.name})', () async {
            connection = FakeTransportConnection();
            events = [];
            session = time.run(
              () => CentralClientSession(
                id: 'session-1',
                connection: connection,
                serverRegistry: registry,
              )..events.listen(events.add),
            );
            await body();
            time.run(session.dispose);
          });

      Future<void> receive(Message message) {
        time.run(() => connection.receive(wireCodec.encode(message)!));
        return time.flush();
      }

      /// Joins, then sends two changes in a row; the first one fails.
      Future<OriginalFault> failOnce() async {
        await receive(
          const DocumentStatusRequestMessage(documentId: documentId),
        );
        connection.sent.clear();
        events.clear();
        final fault = OriginalFault();
        SlowCalls.once(registry.before, call, fault.raise);
        final author = CRDTDocument(peerId: testPeerId(1));
        listOf(author)
          ..insert(0, 'a')
          ..insert(1, 'b');
        for (final change in author.exportChanges()) {
          await receive(ChangeMessage(documentId: documentId, change: change));
        }
        return fault;
      }

      sessionTest('it tells at once, asks for nothing and closes later',
          () async {
        final fault = await failOnce();
        final error = events.singleWhere(
          (e) => e.type == SessionEventType.error,
        );
        expect(error, fault.isCarried);
        expect(connection.sent, isEmpty);

        await time.elapse(closeDelay - const Duration(seconds: 1));
        expect(connection.isConnected, isTrue);
        await time.elapse(const Duration(seconds: 1));
        expect(connection.isClosed, isTrue);
        expect(events.last.message, contains('registry'));
      });

      for (final ends in [false, true]) {
        sessionTest(
            'no later change hides that it is missing, '
            'session ${ends ? 'closed' : 'open'}', () async {
          await receive(
            const DocumentStatusRequestMessage(documentId: documentId),
          );
          final gate = Completer<void>();
          SlowCalls.once(
            registry.before,
            call,
            () => gate.future.then((_) => OriginalFault().raise()),
          );
          final author = CRDTDocument(peerId: testPeerId(1));
          final list = listOf(author)..insert(0, 'a');
          final failing = author.exportChanges().single;
          // The change after it no longer depends on it.
          author.takeSnapshot();
          list.insert(1, 'b');
          for (final change in [failing, author.exportChanges().single]) {
            await receive(
              ChangeMessage(documentId: documentId, change: change),
            );
          }
          if (ends) {
            await time.complete(session.close);
          }

          gate.complete();
          await time.flush();

          final served = registry.documents[documentId]!;
          expect(served.getVersionVector().entries, isEmpty);
        });
      }

      sessionTest('a session that ends first leaves no close behind', () async {
        await failOnce();
        expect(time.async.pendingTimers, hasLength(2));
        await time.complete(session.close);
        expect(time.async.pendingTimers, isEmpty);
      });
    }
  });
}

/// Fails for good on some changes, as a storage with a limit on their size.
class _RefusingRegistry extends SlowRegistry {
  _RefusingRegistry(this._refuses);

  final bool Function(OperationId id) _refuses;

  @override
  Future<bool> applyChange(String documentId, Change change) => _refuses(
        change.id,
      )
          ? OriginalFault().raise()
          : super.applyChange(documentId, change);
}
