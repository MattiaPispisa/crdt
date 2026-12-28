// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/common/common.dart';
import 'package:crdt_lf_sync/src/central/server/central_client_session.dart';
import 'package:crdt_lf_sync/src/central/server/in_memory_server_registry.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';
import 'package:test/test.dart';

import '../../utils/failing_document.dart';
import '../../utils/fake_connection.dart';
import '../../utils/original_fault.dart';
import '../../utils/scripted_connector.dart';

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

    CRDTListHandler<String> listOf(CRDTDocument document) =>
        CRDTListHandler<String>(
          document,
          'list',
          handlerType: 'CRDTListHandler<String>',
        );

    Future<void> handshake({
      VersionVector? versionVector,
      int protocolVersion = Protocol.protocolVersion,
      SyncCapabilities? capabilities,
    }) async {
      connection.receive(
        wireCodec.encode(
          HandshakeRequestMessage(
            author: PeerId.generate(),
            documentId: documentId,
            versionVector: versionVector ?? VersionVector({}),
            protocolVersion: protocolVersion,
            capabilities: capabilities,
          ),
        )!,
      );
      await Future<void>.delayed(Duration.zero);
    }

    test('responds with an error for a handshake on a missing document',
        () async {
      await handshake();

      final errors = decodeSent().whereType<ErrorMessage>().toList();
      expect(errors, hasLength(1));
      expect(errors.single.code, Protocol.errorDocumentNotFound);
    });

    test('completes the handshake for an existing document', () async {
      await registry.addDocument(documentId);
      await handshake();

      expect(decodeSent().whereType<HandshakeResponseMessage>(), hasLength(1));
      expect(
        events
            .where((e) => e.type == CentralSessionEventType.handshakeCompleted),
        hasLength(1),
      );
      expect(session.isSubscribedTo(documentId), isTrue);
    });

    test('refuses a client that speaks another protocol version', () async {
      await registry.addDocument(documentId);
      await handshake(protocolVersion: Protocol.protocolVersion + 1);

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
      final list = CRDTListHandler<String>(
        author,
        'list',
        handlerType: 'CRDTListHandler<String>',
      )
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

      await handshake(
        capabilities: SyncCapabilities(
          DocumentCapabilities({
            type: const HandlerFormats(
              operationKinds: {OperationType.kindInsert},
            ),
          }),
        ),
      );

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
      CRDTListHandler<String>(
        authorDoc,
        'list',
        handlerType: 'CRDTListHandler<String>',
      ).insert(0, 'x');
      final change = authorDoc.exportChanges().first;

      connection.receive(
        wireCodec.encode(
          ChangeMessage(change: change, documentId: documentId),
        )!,
      );
      await Future<void>.delayed(Duration.zero);

      expect(events.where((e) => e.type == SessionEventType.error), isNotEmpty);
      expect(
        events.where((e) => e.type == CentralSessionEventType.changeApplied),
        isEmpty,
      );
    });

    test('applies a change from a subscribed client and reports it', () async {
      await registry.addDocument(documentId);
      final serverList = listOf((await registry.getDocument(documentId))!);
      await handshake();

      final author = CRDTDocument(peerId: PeerId.generate());
      listOf(author).insert(0, 'x');
      final change = author.exportChanges().single;
      connection.receive(
        wireCodec.encode(
          ChangeMessage(change: change, documentId: documentId),
        )!,
      );
      await pumpEventQueue();

      expect(serverList.value, ['x']);
      final applied =
          events.whereType<CentralSessionEventChangeApplied>().single;
      expect(applied.documentId, documentId);
      expect(applied.change.id, change.id);
    });

    test('a batch goes on past a change it cannot apply', () async {
      await registry.addDocument(documentId);
      final serverList = listOf((await registry.getDocument(documentId))!);
      await handshake();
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
      connection.receive(
        wireCodec.encode(
          ChangesMessage(
            changes: [first, orphan, last],
            documentId: documentId,
          ),
        )!,
      );
      await pumpEventQueue();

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
      await handshake();
      connection.sent.clear();
      events.clear();
      await registry.removeDocument(documentId);

      final author = CRDTDocument(peerId: PeerId.generate());
      listOf(author).insert(0, 'x');
      final change = author.exportChanges().single;
      connection.receive(
        wireCodec.encode(
          ChangeMessage(change: change, documentId: documentId),
        )!,
      );
      await pumpEventQueue();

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
        connection.receive(
          wireCodec.encode(
            DocumentStatusRequestMessage(
              documentId: documentId,
              versionVector: versionVector,
            ),
          )!,
        );
        await pumpEventQueue();
        return decodeSent().whereType<DocumentStatusMessage>().single;
      }

      test('on a handshake is the snapshot and the newer changes', () async {
        await handshake(versionVector: clientVersion);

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
        final status = await requestStatus(clientVersion);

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

      Future<void> receiveChange() async {
        connection.receive(
          wireCodec.encode(
            ChangeMessage(change: change, documentId: documentId),
          )!,
        );
        await pumpEventQueue();
      }

      setUp(() {
        final author = CRDTDocument(peerId: PeerId.generate());
        CRDTListHandler<String>(
          author,
          'list',
          handlerType: 'CRDTListHandler<String>',
        ).insert(0, 'x');
        change = author.exportChanges().single;
      });

      test('already known emits no event', () async {
        await registry.addDocument(documentId);
        await handshake();
        await receiveChange();
        events.clear();

        await receiveChange();

        expect(events, isEmpty);
      });

      test('the registry fails on is an event with its cause', () async {
        final fault = OriginalFault();
        final document = FailingDocument(fault);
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
        await handshake();

        await receiveChange();

        final error = events
            .whereType<SessionEventGeneric>()
            .singleWhere((e) => e.type == SessionEventType.error);
        expect(error, fault.isCarried);
        expect(error.message, contains('${change.id}'));
      });

      test('with a missing dependency asks for a re-sync', () async {
        final document = FailingDocument(
          OriginalFault(const MissingDependencyException('gap')),
        );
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
        events.clear();
        session.events.listen(events.add);
        await handshake();

        await receiveChange();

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

    test('serves a document status request and subscribes the client',
        () async {
      await registry.addDocument(documentId);

      connection.receive(
        wireCodec.encode(
          DocumentStatusRequestMessage(
            documentId: documentId,
            versionVector: VersionVector({}),
          ),
        )!,
      );
      await Future<void>.delayed(Duration.zero);

      expect(decodeSent().whereType<DocumentStatusMessage>(), hasLength(1));
      expect(session.isSubscribedTo(documentId), isTrue);
      expect(
        events.where(
          (e) => e.type == CentralSessionEventType.documentStatusCreated,
        ),
        hasLength(1),
      );
    });

    test('errors on a document status request for a missing document',
        () async {
      connection.receive(
        wireCodec.encode(
          const DocumentStatusRequestMessage(documentId: documentId),
        )!,
      );
      await Future<void>.delayed(Duration.zero);

      final errors = decodeSent().whereType<ErrorMessage>().toList();
      expect(errors, hasLength(1));
      expect(errors.single.code, Protocol.errorDocumentNotFound);
    });

    test('replies to a ping with a pong and records the version vector',
        () async {
      final doc = CRDTDocument(peerId: PeerId.generate());
      CRDTListHandler<String>(
        doc,
        'list',
        handlerType: 'CRDTListHandler<String>',
      ).insert(0, 'x');
      final vv = doc.getVersionVector();

      connection.receive(
        wireCodec.encode(
          PingMessage(documentId: documentId, timestamp: 7, versionVector: vv),
        )!,
      );
      await Future<void>.delayed(Duration.zero);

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

      connection.receive(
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
      await Future<void>.delayed(Duration.zero);

      final errors = decodeSent().whereType<ErrorMessage>().toList();
      expect(errors, hasLength(1));
      expect(errors.single.code, Protocol.errorInvalidMessage);
      // The answer names no document: the frame did not decode, so the server
      // does not read one out of it. A client takes an error that names none.
      expect(errors.single.documentId, isEmpty);
      expect(decodeSent().whereType<HandshakeResponseMessage>(), isEmpty);
    });
  });
}
