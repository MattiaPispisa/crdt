// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:hlc_dart/hlc_dart.dart';
import 'package:test/test.dart';

import '../../utils/mock_handler.dart';
import '../../utils/mock_operation.dart';
import '../../utils/mock_session_client.dart';

void main() {
  group('CentralSyncManager', () {
    late CRDTDocument document;
    late MockCRDTSessionClient mockClient;
    late CentralSyncManager syncManager;
    late MockHandler handler;
    late PeerId peerId;
    late List<SyncFault> faults;

    List<String> lettersOf(CRDTFugueTextHandler text) => text.value.split('');

    List<OperationId> changeIds() =>
        [for (final change in document.exportChanges()) change.id];

    setUp(() {
      peerId = PeerId.generate();
      document = CRDTDocument(peerId: peerId);
      handler = MockHandler(document);
      mockClient = MockCRDTSessionClient(
        document: document,
        author: peerId,
      )..clearSentMessages();
      faults = [];
      mockClient.faults.listen(faults.add);
      syncManager = CentralSyncManager(
        document: document,
        client: mockClient,
      );
    });

    tearDown(() {
      syncManager.dispose();
      mockClient.dispose();
      document.dispose();
    });

    group('Constructor', () {
      test('should initialize with document and client', () {
        expect(syncManager.document, equals(document));
        expect(syncManager.client, equals(mockClient));
      });
    });

    group('applyChange', () {
      test('should apply change to document successfully', () async {
        final operation = MockOperation(handler);
        final peer = PeerId.generate();
        final change = Change(
          id: OperationId(peer, HybridLogicalClock(l: 1, c: 1)),
          operation: operation,
          deps: {},
          author: peer,
        );

        syncManager.applyChange(change);
        await pumpEventQueue();

        expect(changeIds(), [change.id]);
        expect(mockClient.sentMessages, isEmpty);
        expect(faults, isEmpty);
      });

      test('does not request a status for a failure a resync cannot fix',
          () async {
        // Only a causal gap is worth re-serving the document for. Anything
        // else (an undecodable operation, a disposed document) fails the same
        // way on the served copy, so asking again is a loop, not a recovery.
        final operation = MockOperation(handler);
        final peer = PeerId.generate();
        final change = Change(
          id: OperationId(peer, HybridLogicalClock(l: 1, c: 1)),
          operation: operation,
          deps: {},
          author: peer,
        );

        document.dispose();

        // Reported, never thrown: this runs inside the socket's read callback,
        // where a throw reaches no `catch` and no `onError` and ends up as an
        // uncaught zone error — a crash on Flutter.
        expect(() => syncManager.applyChange(change), returnsNormally);

        await pumpEventQueue();
        expect(mockClient.sentMessages, isEmpty);
        expect(faults, hasLength(1));
        expect(faults.single.error, isA<DocumentDisposedException>());
        expect(faults.single.stackTrace, isNotNull);
      });

      test('should handle error when requesting missing changes gracefully',
          () async {
        mockClient.setShouldThrowOnSendMessage = true;

        final operation = MockOperation(handler);
        final peer = PeerId.generate();
        final nonReadyChange = Change(
          id: OperationId(peer, HybridLogicalClock(l: 2, c: 1)),
          operation: operation,
          deps: {
            OperationId(PeerId.generate(), HybridLogicalClock(l: 1, c: 1)),
          },
          author: peer,
        );

        // This should not throw even when the client throws
        expect(() => syncManager.applyChange(nonReadyChange), returnsNormally);

        // Wait for the async operation to complete
        await pumpEventQueue();

        expect(mockClient.sentMessages.length, equals(0));
      });
    });

    group('applyChanges', () {
      test('should apply multiple changes successfully', () async {
        final operation = MockOperation(handler);
        final peer1 = PeerId.generate();
        final peer2 = PeerId.generate();
        final changes = [
          Change(
            id: OperationId(peer1, HybridLogicalClock(l: 1, c: 1)),
            operation: operation,
            deps: {},
            author: peer1,
          ),
          Change(
            id: OperationId(peer2, HybridLogicalClock(l: 1, c: 2)),
            operation: operation,
            deps: {},
            author: peer2,
          ),
        ];

        syncManager.applyChanges(changes);
        await pumpEventQueue();

        expect(changeIds(), changes.map((change) => change.id));
        expect(mockClient.sentMessages, isEmpty);
        expect(faults, isEmpty);
      });

      test('should apply empty list of changes without error', () async {
        syncManager.applyChanges([]);
        await pumpEventQueue();

        expect(changeIds(), isEmpty);
        expect(mockClient.sentMessages, isEmpty);
        expect(faults, isEmpty);
      });

      test(
          'should handle mixed valid and invalid changes '
          'requesting missing data one time', () async {
        mockClient.clearSentMessages();

        final operation = MockOperation(handler);
        final peerA = PeerId.generate();
        final peerB = PeerId.generate();
        final peerC = PeerId.generate();
        final peerD = PeerId.generate();
        final validChange = Change(
          id: OperationId(peerA, HybridLogicalClock(l: 1, c: 1)),
          operation: operation,
          deps: {},
          author: peerA,
        );

        final invalidChange = Change(
          id: OperationId(peerB, HybridLogicalClock(l: 2, c: 1)),
          operation: operation,
          deps: {
            OperationId(PeerId.generate(), HybridLogicalClock(l: 1, c: 2)),
          },
          author: peerB,
        );

        final secondInvalidChange = Change(
          id: OperationId(peerC, HybridLogicalClock(l: 3, c: 1)),
          operation: operation,
          deps: {
            OperationId(PeerId.generate(), HybridLogicalClock(l: 1, c: 2)),
          },
          author: peerC,
        );

        final lastValidChange = Change(
          id: OperationId(peerD, HybridLogicalClock(l: 4, c: 1)),
          operation: operation,
          deps: {},
          author: peerD,
        );

        syncManager.applyChanges([
          validChange,
          invalidChange,
          secondInvalidChange,
          lastValidChange,
        ]);

        // Wait for async operations
        await pumpEventQueue();

        expect(changeIds(), [validChange.id, lastValidChange.id]);
        final snapshotRequests =
            mockClient.getSentMessagesOfType<DocumentStatusRequestMessage>();
        expect(snapshotRequests.length, equals(1));
        expect(faults, isEmpty);
      });
    });

    group('merge', () {
      test('should apply snapshot successfully', () async {
        final snapshot = Snapshot(
          id: 'test-snapshot',
          versionVector: VersionVector(
            {peerId: HybridLogicalClock(l: 1, c: 1)},
          ),
          data: {'test-handler': Uint8List.fromList(utf8.encode('test_state'))},
        );

        final imported = syncManager.import(
          serverVersionVector: snapshot.versionVector,
          snapshot: snapshot,
          changes: [],
        );
        await pumpEventQueue();

        expect(imported, isTrue);
        expect(document.snapshot?.id, snapshot.id);
        expect(faults, isEmpty);
      });

      test('should send local changes newer than server when client ahead',
          () async {
        mockClient.clearSentMessages();

        // Create some local changes
        final operation = MockOperation(handler);
        document
          ..createChange(operation)
          ..createChange(MockOperation(handler));

        // Wait for local changes to be processed
        await pumpEventQueue();

        final localChangesCount = mockClient.sentMessages.length;

        // Now merge with snapshot that has older version
        final olderPeerId = PeerId.generate();
        final snapshot = Snapshot(
          id: 'test-snapshot',
          versionVector: VersionVector(
            {olderPeerId: HybridLogicalClock(l: 1, c: 1)},
          ),
          data: {'test-handler': Uint8List.fromList(utf8.encode('test_state'))},
        );

        syncManager.import(
          serverVersionVector: snapshot.versionVector,
          snapshot: snapshot,
          changes: [],
        );

        // Wait for async operations
        await pumpEventQueue();

        // Should have sent local changes via merge
        expect(mockClient.sentMessages.length, greaterThan(localChangesCount));
        final changesMessages =
            mockClient.getSentMessagesOfType<ChangesMessage>();
        expect(changesMessages, isNotEmpty);
      });

      test('should not send changes if server is ahead', () async {
        mockClient.clearSentMessages();

        // Create local change
        final operation = MockOperation(handler);
        document.createChange(operation);

        // Get the current version
        final currentVV = document.getVersionVector();

        // Merge with snapshot that includes the client's change
        final snapshot = Snapshot(
          id: 'test-snapshot',
          versionVector: currentVV.mutable(),
          data: {'test-handler': Uint8List.fromList(utf8.encode('test_state'))},
        );

        // Add a newer change on the snapshot
        snapshot.versionVector.update(peerId, HybridLogicalClock(l: 10, c: 1));

        syncManager.import(
          serverVersionVector: snapshot.versionVector,
          snapshot: snapshot,
          changes: [],
        );

        // Wait for async operations
        await pumpEventQueue();

        // Should not send additional changes
        final changesMessages =
            mockClient.getSentMessagesOfType<ChangesMessage>();
        expect(changesMessages, isEmpty);
      });

      test('should handle changes from multiple peers correctly', () async {
        mockClient.clearSentMessages();

        final otherPeerId = PeerId.generate();
        final operation = MockOperation(handler);

        // Create local change
        final localChange = document.createChange(operation);

        // Merge with server changes from another peer
        final serverChange = Change(
          id: OperationId(otherPeerId, HybridLogicalClock(l: 1, c: 1)),
          operation: operation,
          deps: {},
          author: otherPeerId,
        );

        syncManager.import(
          serverVersionVector: VersionVector({otherPeerId: serverChange.hlc}),
          changes: [serverChange],
        );

        // Wait for async operations
        await pumpEventQueue();

        expect(
          changeIds(),
          unorderedEquals([localChange.id, serverChange.id]),
        );
        // The server gets back the local change, and not its own.
        final sent = mockClient.getSentMessagesOfType<ChangesMessage>().single
            as ChangesMessage;
        expect(sent.changes.map((change) => change.id), [localChange.id]);
      });

      test('should compute server version vector correctly', () async {
        mockClient.clearSentMessages();

        final otherPeerId = PeerId.generate();
        final operation = MockOperation(handler);

        // Create some local changes
        final localChanges = [
          document.createChange(operation),
          document.createChange(MockOperation(handler)),
        ];

        // Wait for local changes
        await pumpEventQueue();

        // Merge with server that has snapshot + changes
        final snapshot = Snapshot(
          id: 'test-snapshot',
          versionVector: VersionVector({
            otherPeerId: HybridLogicalClock(l: 5, c: 1),
          }),
          data: {'test-handler': Uint8List.fromList(utf8.encode('test_state'))},
        );

        final serverChange = Change(
          id: OperationId(otherPeerId, HybridLogicalClock(l: 6, c: 1)),
          operation: operation,
          deps: {},
          author: otherPeerId,
        );

        syncManager.import(
          serverVersionVector: VersionVector({otherPeerId: serverChange.hlc}),
          snapshot: snapshot,
          changes: [serverChange],
        );

        // Wait for async operations
        await pumpEventQueue();

        // The server gets back the local changes, and not its own.
        final sent = mockClient.getSentMessagesOfType<ChangesMessage>().single
            as ChangesMessage;
        expect(
          sent.changes.map((change) => change.id),
          localChanges.map((change) => change.id),
        );
      });
    });

    group('a state, when the document has a snapshot of its own', () {
      late CRDTDocument server;

      CRDTFugueTextHandler textOf(CRDTDocument document) =>
          document.registeredHandlers['text'] as CRDTFugueTextHandler? ??
          CRDTFugueTextHandler(document, 'text');

      void write(CRDTDocument on, String text) {
        final handler = textOf(on);
        handler.insert(handler.length, text);
      }

      void share(CRDTDocument from, CRDTDocument to) =>
          to.importChanges(from.exportChanges());

      /// Imports what [server] answers to a client at [clientVersion].
      bool serve({VersionVector? clientVersion}) => syncManager.import(
            snapshot: server.snapshot,
            changes: server.exportChangesNewerThan(
              clientVersion ?? document.getVersionVector(),
            ),
            serverVersionVector: server.getVersionVector(),
          );

      Future<List<OperationId>> sentIds() async {
        await pumpEventQueue();
        return [
          for (final message in mockClient.sentMessages)
            if (message is ChangesMessage)
              for (final change in message.changes) change.id
            else if (message is ChangeMessage)
              message.change.id,
        ];
      }

      setUp(() {
        server = CRDTDocument();
        textOf(server);
      });

      tearDown(() => server.dispose());

      /// [document] and [server] at one version, with an equal snapshot.
      void align() {
        write(document, 'a');
        share(document, server);
        document.takeSnapshot();
        server.takeSnapshot();
      }

      test('that is newer imports the changes', () async {
        align();
        write(document, 'b');
        share(document, server);
        document.takeSnapshot();
        write(server, 'c');

        expect(serve(), isTrue);

        expect(textOf(document).value, 'abc');
        expect(document.exportChanges(), hasLength(1));
        await pumpEventQueue();
        expect(faults, isEmpty);
      });

      for (final isEqual in [true, false]) {
        test(
            'that is ${isEqual ? 'equal' : 'newer'} keeps the undo and the '
            'handlers, with nothing new', () async {
          align();
          if (!isEqual) {
            write(document, 'b');
            share(document, server);
            document.takeSnapshot();
          }
          final undo = CRDTUndoManager(document)..track(textOf(document));
          write(document, 'c');
          share(document, server);
          final value = textOf(document).value;
          final snapshot = document.snapshot!.id;
          final events = <Object>[];
          document.events.listen(events.add);
          textOf(document).watch().listen(events.add);
          await pumpEventQueue();
          events.clear();

          expect(serve(), isTrue);
          await pumpEventQueue();

          expect(events, isEmpty);
          expect(document.snapshot!.id, snapshot);
          undo.undo();
          expect(textOf(document).value, value.replaceAll('c', ''));
        });
      }

      test('that is older prunes up to the one of the server', () async {
        align();
        write(server, 'b');
        server.takeSnapshot();
        write(document, 'c');
        final unsent = document.exportChanges().single.id;
        await pumpEventQueue();
        mockClient.clearSentMessages();

        expect(serve(), isTrue);

        expect(lettersOf(textOf(document)), unorderedEquals(['a', 'b', 'c']));
        expect(document.snapshot!.id, server.snapshot!.id);
        expect(changeIds(), [unsent]);
        expect(await sentIds(), [unsent]);
      });

      group('that is older than one of the server, with newer edits,', () {
        setUp(() {
          align();
          write(document, 'b');
          share(document, server);
          server.takeSnapshot();
          write(document, 'c');
        });

        test('keeps the version of the document', () {
          final version = document.getVersionVector().toBytes();

          expect(serve(), isTrue);

          expect(document.getVersionVector().toBytes(), version);
          document.takeSnapshot();
          expect(textOf(document).value, 'abc');
        });

        test('does not hide what was pruned before', () async {
          expect(serve(), isTrue);
          await pumpEventQueue();
          mockClient.clearSentMessages();
          server = CRDTDocument();

          syncManager.onOpening();
          expect(serve(), isFalse);

          expect(await sentIds(), isEmpty);
          expect(textOf(document).value, 'abc');
        });
      });

      test('gets pruned by an aligned snapshot', () {
        align();
        write(document, 'b');
        share(document, server);
        server.takeSnapshot();
        expect(changeIds(), hasLength(1));

        expect(serve(), isTrue);

        expect(changeIds(), isEmpty);
        expect(textOf(document).value, 'ab');
      });

      test('that is newer keeps the changes the server lacks', () async {
        align();
        write(document, 'b');
        document.takeSnapshot(pruneHistory: false);
        write(document, 'c');
        final unsent = changeIds();
        await pumpEventQueue();
        mockClient.clearSentMessages();

        expect(serve(), isTrue);

        expect(unsent, hasLength(2));
        expect(changeIds(), unsent);
        expect(await sentIds(), unsent);
      });

      test('that is concurrent, with other content, merges', () async {
        write(document, 'a');
        document.takeSnapshot(pruneHistory: false);
        final unsent = changeIds();
        server = CRDTDocument();
        CRDTFugueTextHandler(server, 'title').insert(0, 'title');
        server.takeSnapshot();
        await pumpEventQueue();
        mockClient.clearSentMessages();

        expect(serve(), isTrue);

        expect(textOf(document).value, 'a');
        expect(CRDTFugueTextHandler(document, 'title').value, 'title');
        expect(changeIds(), unsent);
        expect(await sentIds(), unsent);
        expect(faults, isEmpty);
      });

      test('that is concurrent does not hide what a merge pruned', () async {
        write(document, 'a');
        share(document, server);
        CRDTFugueTextHandler(document, 'unsent').insert(0, 'b');
        document.takeSnapshot(pruneHistory: false);
        final other = CRDTDocument();
        CRDTFugueTextHandler(other, 'title').insert(0, 'title');
        share(other, server);
        server.takeSnapshot();
        expect(serve(), isTrue);
        expect(changeIds(), hasLength(1));
        await pumpEventQueue();
        mockClient.clearSentMessages();
        // Another client was the first to come back.
        server = CRDTDocument();
        share(other, server);

        syncManager.onOpening();
        expect(serve(), isFalse);

        expect(await sentIds(), isEmpty);
        expect(faults.single.kind, SyncFaultKind.data);
        expect(textOf(document).value, 'a');
      });

      test('that is concurrent, with equal content, merges', () async {
        document
          ..createChange(MockOperation(handler))
          ..takeSnapshot(pruneHistory: false);
        final unsent = changeIds();
        server
          ..createChange(MockOperation(MockHandler(server)))
          ..takeSnapshot();
        await pumpEventQueue();
        mockClient.clearSentMessages();

        expect(serve(), isTrue);

        expect(
          document.getVersionVector().isStrictlyNewerOrEqualThan(
                server.getVersionVector(),
              ),
          isTrue,
        );
        expect(await sentIds(), unsent);
        expect(faults, isEmpty);
      });

      test(
          'that is concurrent is no fault when the document has all the '
          'server has', () async {
        // The document has the snapshot {A: 2, B: 1} and the changes of B.
        // The server has the snapshot {A: 1, B: 2} and the last change of A.
        final other = CRDTDocument();
        write(document, 'a');
        share(document, other);
        share(document, server);
        write(other, 'b');
        final firstOfOther = other.exportChanges().last;
        write(document, 'c');
        document
          ..applyChange(firstOfOther)
          ..takeSnapshot();
        write(other, 'd');
        share(other, server);
        server.takeSnapshot();
        document.importChanges(other.exportChanges());
        final lastOfDocument = document.snapshot!.versionVector[peerId]!;
        write(document, 'unsent');
        final unsent = changeIds().last;
        await pumpEventQueue();
        final live = mockClient.sentMessages.whereType<ChangeMessage>();
        server.applyChange(
          live.map((m) => m.change).firstWhere((c) => c.hlc == lastOfDocument),
        );
        mockClient.clearSentMessages();
        final value = textOf(document).value;
        expect(
          () => CRDTDocument()
            ..importSnapshot(document.snapshot!)
            ..mergeSnapshot(server.snapshot!),
          throwsA(isA<ConcurrentSnapshotException>()),
        );

        expect(serve(clientVersion: VersionVector({})), isTrue);

        expect(textOf(document).value, value);
        expect(await sentIds(), [unsent]);
        expect(faults, isEmpty);
      });

      group('that cannot merge with the one of the server', () {
        /// The server lacks a change of [document], and the other way round.
        void diverge() {
          write(document, 'mine');
          document.takeSnapshot(pruneHistory: false);
          write(server, 'theirs');
          server.takeSnapshot();
        }

        Future<void> clearSent() async {
          await pumpEventQueue();
          mockClient.clearSentMessages();
        }

        test('stops the client on the first state', () async {
          diverge();
          await clearSent();

          expect(serve(), isFalse);
          write(document, '!');

          expect(await sentIds(), isEmpty);
          expect(faults.single.kind, SyncFaultKind.data);
          expect(faults.single.error, isA<ConcurrentSnapshotException>());
          expect(textOf(document).value, 'mine!');
        });

        test('imports no change until a state goes in', () async {
          diverge();
          await clearSent();
          serve();
          final version = document.getVersionVector().toBytes();

          // It depends on nothing: the server pruned what came before.
          write(server, '!');
          syncManager.applyChanges(server.exportChanges());
          expect(serve(), isFalse);
          await pumpEventQueue();

          expect(document.getVersionVector().toBytes(), version);
          expect(mockClient.sentMessages, isEmpty);
          expect(faults, hasLength(2));

          server
            ..importChanges(document.exportChanges())
            ..takeSnapshot();
          expect(serve(), isTrue);
          expect(textOf(document).value, textOf(server).value);
          write(document, '?');
          expect(await sentIds(), hasLength(1));
        });

        test('is only a fault on a later state', () async {
          expect(serve(), isTrue);
          diverge();
          await clearSent();

          expect(serve(), isFalse);
          write(document, '!');

          expect(await sentIds(), hasLength(1));
          expect(faults, hasLength(1));
        });
      });
    });

    test('what the server lacks goes in causal order', () async {
      final other = CRDTDocument();
      final texts = [
        CRDTFugueTextHandler(document, 'text'),
        CRDTFugueTextHandler(other, 'text'),
      ];
      for (var i = 0; i < 4; i++) {
        texts[i % 2].insert(i, '$i');
        other.importChanges(document.exportChanges());
        document.importChanges(other.exportChanges());
      }
      await pumpEventQueue();
      mockClient.clearSentMessages();

      syncManager.import(serverVersionVector: VersionVector({}));
      await pumpEventQueue();

      final sent = mockClient.sentMessages.single as ChangesMessage;
      final server = CRDTDocument();
      expect(sent.changes.map(server.applyChange).toList(), [
        for (final _ in sent.changes) true,
      ]);
      expect(CRDTFugueTextHandler(server, 'text').value, '0123');
    });

    test('each change with a gap asks for the state', () async {
      final author = CRDTDocument();
      final text = CRDTFugueTextHandler(author, 'text');
      for (var i = 0; i < 3; i++) {
        text.insert(i, '$i');
      }

      author.exportChanges().skip(1).forEach(syncManager.applyChange);
      await pumpEventQueue();

      expect(mockClient.sentMessages, hasLength(2));
      expect(
        mockClient.sentMessages,
        everyElement(isA<DocumentStatusRequestMessage>()),
      );
    });

    group('changes that only the snapshot of the document holds', () {
      late CRDTDocument author;
      late List<Change> history;
      late CRDTFugueTextHandler text;

      setUp(() {
        author = CRDTDocument();
        final written = CRDTFugueTextHandler(author, 'text');
        for (final char in 'abc'.split('')) {
          written.insert(written.length, char);
        }
        history = author.exportChanges();
        document.importSnapshot(author.takeSnapshot());
        text = CRDTFugueTextHandler(document, 'text');
      });

      tearDown(() => author.dispose());

      /// Imports the state of a server that holds [held].
      bool serve([List<Change> held = const [], Snapshot? snapshot]) {
        final version = snapshot?.versionVector.mutable() ?? VersionVector({});
        for (final change in held) {
          version.update(change.author, change.hlc);
        }
        return syncManager.import(
          snapshot: snapshot,
          changes: held,
          serverVersionVector: version,
        );
      }

      Change changeOf(CRDTDocument writer, String text) {
        final handler = writer.registeredHandlers['text'];
        (handler as CRDTFugueTextHandler? ??
                CRDTFugueTextHandler(writer, 'text'))
            .insert(0, text);
        return writer.exportChanges().last;
      }

      Future<List<Message>> sent() async {
        await pumpEventQueue();
        return mockClient.sentMessages;
      }

      test('stop the client with one fault, until a state has them', () async {
        expect(serve(), isFalse);
        text.insert(3, '!');
        expect(serve(history.sublist(0, 2)), isFalse);

        expect(await sent(), isEmpty);
        expect(faults.single.kind, SyncFaultKind.data);
        expect('${faults.single.error}', contains('${author.peerId}'));

        expect(serve(history), isTrue);

        final changes = (await sent()).single as ChangesMessage;
        expect(faults, hasLength(1));
        expect(changes.changes, hasLength(1));
        expect(text.value, 'abc!');
      });

      test('ask for the state when their author is heard', () async {
        final other = changeOf(CRDTDocument(), 'x');
        serve();

        syncManager.applyChange(other);
        expect(await sent(), isEmpty);
        expect(lettersOf(text), unorderedEquals(['a', 'b', 'c', 'x']));

        syncManager.applyChange(history[0]);
        expect(await sent(), hasLength(1));
        syncManager.applyChanges(history.sublist(1));
        expect(await sent(), hasLength(1));

        expect(serve([other, history[0]]), isFalse);
        expect(await sent(), hasLength(2));
        expect(serve([other, history[0]]), isFalse);
        syncManager.applyChange(history[2]);
        expect(await sent(), everyElement(isA<DocumentStatusRequestMessage>()));
        expect(mockClient.sentMessages, hasLength(3));

        expect(serve([other, ...history]), isTrue);
        expect(lettersOf(text), unorderedEquals(['a', 'b', 'c', 'x']));
        expect(await sent(), hasLength(3));
        syncManager.applyChange(history[2]);
        expect(await sent(), hasLength(3));
      });

      test('let in what a state can merge', () async {
        final peer = CRDTDocument();
        CRDTFugueTextHandler(peer, 'title').insert(0, 'title');
        final snapshot = peer.takeSnapshot();

        expect(serve([changeOf(CRDTDocument(), 'x')], snapshot), isFalse);
        await pumpEventQueue();

        expect(faults, hasLength(1));
        expect(lettersOf(text), unorderedEquals(['a', 'b', 'c', 'x']));
        expect(CRDTFugueTextHandler(document, 'title').value, 'title');
      });

      test('keep out a snapshot that would replace them', () async {
        final peer = CRDTDocument();
        final first = changeOf(peer, 'x');
        final snapshot = peer.takeSnapshot();
        final next = changeOf(peer, 'y');

        expect(serve([next], snapshot), isFalse);
        syncManager
          ..applyChange(next)
          ..applyChange(history.first);

        expect(await sent(), [isA<DocumentStatusRequestMessage>()]);
        expect(
          faults.single.error,
          isNot(isA<ConcurrentSnapshotException>()),
        );
        expect(text.value, 'abc');

        final server = CRDTDocument()
          ..importChanges([first, ...history])
          ..applyChange(next);
        final merged = server.takeSnapshot();
        expect(serve([], merged), isTrue);
        expect(lettersOf(text), unorderedEquals(['a', 'b', 'c', 'x', 'y']));
      });

      test('are not those the history holds too', () async {
        text.insert(3, '!');
        final unsent = document.exportChanges().single;
        await sent();
        mockClient.clearSentMessages();
        document.takeSnapshot(pruneHistory: false);

        expect(serve(history), isTrue);

        final changes = (await sent()).single as ChangesMessage;
        expect(changes.changes.single.id, unsent.id);
        expect(faults, isEmpty);
      });

      test('are not those of an aligned snapshot of the server', () async {
        final snapshot = document.snapshot!;

        expect(serve([], snapshot), isTrue);
        document.takeSnapshot();
        expect(serve([], snapshot), isTrue);

        expect(await sent(), isEmpty);
        expect(faults, isEmpty);
      });

      test('are not those a later state is too old for', () async {
        serve(history);
        text.insert(3, '!');
        document.takeSnapshot();

        expect(serve(history), isTrue);
        await pumpEventQueue();
        expect(faults, isEmpty);
      });
    });

    test('a change the snapshot of the document covers changes nothing',
        () async {
      final author = CRDTDocument();
      CRDTListHandler<String>(author, 'list', handlerType: 'list')
          .insert(0, 'x');
      final change = author.exportChanges().single;
      document.importSnapshot(author.takeSnapshot());
      final list =
          CRDTListHandler<String>(document, 'list', handlerType: 'list');

      syncManager.applyChange(change);

      expect(list.value, ['x']);
      expect(changeIds(), isEmpty);
      await pumpEventQueue();
      expect(faults, isEmpty);
    });

    group('requestDocumentStatus', () {
      test('should send current version vector in request', () async {
        // Create local changes to update version
        final operation = MockOperation(handler);
        document
          ..createChange(operation)
          ..createChange(MockOperation(handler));

        await pumpEventQueue();

        mockClient.clearSentMessages();

        final currentVV = document.getVersionVector();
        await syncManager.requestDocumentStatus();

        await pumpEventQueue();

        final requestMessage =
            mockClient.sentMessages.single as DocumentStatusRequestMessage;
        expect(requestMessage.documentId, document.documentId);
        expect(
          requestMessage.versionVector?.toBytes(),
          equals(currentVV.toBytes()),
        );
      });

      test('should handle errors gracefully', () async {
        mockClient.setShouldThrowOnSendMessage = true;

        expect(() => syncManager.requestDocumentStatus(), returnsNormally);
        await pumpEventQueue();

        expect(mockClient.sentMessages.length, equals(0));
      });
    });

    group('dispose', () {
      test('should cancel local changes subscription', () async {
        syncManager.dispose();

        // Try to create a change after disposal
        mockClient.clearSentMessages();
        final operation = MockOperation(handler);
        document.createChange(operation);
        await pumpEventQueue();

        // No message should be sent since the subscription was cancelled
        expect(mockClient.sentMessages.length, equals(0));
      });

      test('should handle multiple dispose calls gracefully', () {
        syncManager.dispose();
        expect(() => syncManager.dispose(), returnsNormally);
      });
    });

    group('documentId getter', () {
      test('should return document peer ID as string', () async {
        // We can't directly test the private getter,
        // but we can verify it through
        // the messages sent which use this getter
        mockClient.clearSentMessages();
        final operation = MockOperation(handler);
        document.createChange(operation);

        // Wait for the message to be sent
        await pumpEventQueue();
        final sentMessage = mockClient.getLastSentMessage();
        expect(sentMessage!.documentId, equals(document.documentId));
      });
    });

    group('Edge cases and error scenarios', () {
      test('should handle concurrent local changes', () async {
        // One operation per change: a change takes the id of the operation it
        // carries, so reusing the instance would rebuild the same change.
        final futures = <Future<void>>[];
        for (var i = 0; i < 5; i++) {
          futures.add(
            Future<void>(() => document.createChange(MockOperation(handler))),
          );
        }

        await Future.wait(futures);

        // Wait for all async messages to be sent
        await pumpEventQueue();

        // Should have sent 5 change messages
        expect(mockClient.sentMessages.length, equals(5));
        expect(
          mockClient.sentMessages.every((msg) => msg is ChangeMessage),
          isTrue,
        );
      });

      test('should handle merge with only snapshot and no changes', () async {
        mockClient.clearSentMessages();

        final otherPeerId = PeerId.generate();
        final snapshot = Snapshot(
          id: 'test-snapshot',
          versionVector: VersionVector({
            otherPeerId: HybridLogicalClock(l: 1, c: 1),
          }),
          data: {'test-handler': Uint8List.fromList(utf8.encode('test_state'))},
        );

        final imported = syncManager.import(
          serverVersionVector: snapshot.versionVector,
          snapshot: snapshot,
        );

        // Wait for async operations
        await pumpEventQueue();

        expect(imported, isTrue);
        expect(document.snapshot?.id, snapshot.id);
        expect(mockClient.sentMessages, isEmpty);
        expect(faults, isEmpty);
      });

      test('should maintain document state consistency after errors', () async {
        final initialVersion = document.version;

        // Try to apply an invalid change
        final operation = MockOperation(handler);
        final peer = PeerId.generate();
        final invalidChange = Change(
          id: OperationId(peer, HybridLogicalClock(l: 2, c: 1)),
          operation: operation,
          deps: {
            OperationId(PeerId.generate(), HybridLogicalClock(l: 1, c: 2)),
          },
          author: peer,
        );

        syncManager.applyChange(invalidChange);

        // Document version should remain unchanged
        expect(document.version, equals(initialVersion));

        // Wait for async operations
        await pumpEventQueue();

        // Should have requested missing changes
        final request =
            mockClient.sentMessages.single as DocumentStatusRequestMessage;
        expect(request.documentId, document.documentId);
        expect(faults, isEmpty);
      });
    });
  });
}
