// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf/src/snapshot/records.dart';
import 'package:hlc_dart/hlc_dart.dart';
import 'package:test/test.dart';

import '../helpers/handler.dart';

void main() {
  group('CRDTDocument', () {
    late CRDTDocument doc;
    late Handler<dynamic> handler;
    late PeerId author;
    late Operation operation;

    setUp(() {
      author = PeerId.generate();
      doc = CRDTDocument(peerId: author);
      handler = TestHandler(doc);
      operation = TestOperation.fromHandler(handler);
    });

    /// A fresh operation for every change.
    ///
    /// One operation belongs to one change — the change takes its id — so a
    /// test that wants two changes has to build two operations.
    Operation newOperation() => TestOperation.fromHandler(handler);

    test('constructor creates document with generated peerId and id', () {
      final doc1 = CRDTDocument();
      final doc2 = CRDTDocument();

      expect(doc1.peerId, isNotNull);
      expect(doc2.peerId, isNotNull);

      expect(doc1.documentId, isNotNull);
      expect(doc2.documentId, isNotNull);

      expect(doc1.peerId, isNot(equals(doc2.peerId)));
      expect(doc1.documentId, isNot(equals(doc2.documentId)));
    });

    test(
        'constructor creates document with'
        ' provided peerId, id and initial clock', () {
      final doc = CRDTDocument(
        peerId: author,
        documentId: 'docId',
        initialClock: HybridLogicalClock(l: 1, c: 3),
      );
      expect(doc.peerId, equals(author));
      expect(doc.documentId, 'docId');
      expect(doc.hlc, equals(HybridLogicalClock(l: 1, c: 3)));
    });

    test('document should be empty', () {
      final doc = CRDTDocument(peerId: author);
      expect(doc.isEmpty, isTrue);
    });

    test('createChange creates and applies a new change', () {
      final change = doc.createChange(operation);
      expect(change.author, equals(author));
      expect(change.payloadBytes(), equals(operation.toBytes()));
      expect(doc.version, equals({change.id}));
    });

    test('clock increment on createChange', () {
      doc.createChange(newOperation());
      final clock1 = doc.hlc;
      doc.createChange(newOperation());
      final clock2 = doc.hlc;

      expect(clock1, isNot(equals(clock2)));
      expect(clock1.happenedBefore(clock2), isTrue);
    });

    test('prepareMutation spends a clock value without writing anything', () {
      // It exists so two documents can be brought to the same tick on purpose
      // — a tie in the clock is otherwise a once-a-year race. It must move the
      // clock and nothing else.
      final before = doc.hlc;

      doc.prepareMutation();

      expect(before.happenedBefore(doc.hlc), isTrue);
      expect(doc.version, isEmpty);
      expect(doc.isEmpty, isTrue);
    });

    test('createChange refuses an operation that already has a change', () {
      // The stamp an operation carries is the id of the change that carries
      // it, and it is what every last-writer-wins comparison reads. Letting one
      // operation into two changes would put the same mark on both.
      doc.createChange(operation);

      expect(() => doc.createChange(operation), throwsStateError);
    });

    test('createChange with physical time uses provided time', () {
      const physicalTime = 1000;
      final change = doc.createChange(operation, physicalTime: physicalTime);
      expect(change.hlc.l, equals(physicalTime));
    });

    test('applyChange applies a new change', () {
      final change = Change(
        id: OperationId(author, HybridLogicalClock(l: 1, c: 1)),
        operation: operation,
        deps: {},
        author: author,
      );

      final applied = doc.applyChange(change);
      expect(applied, isTrue);
      expect(doc.version, equals({change.id}));
    });

    test('applyChange does not apply duplicate change', () {
      final change = Change(
        id: OperationId(author, HybridLogicalClock(l: 1, c: 1)),
        operation: operation,
        deps: {},
        author: author,
      );

      doc.applyChange(change);
      final applied = doc.applyChange(change);
      expect(applied, isFalse);
    });

    test('exportChanges returns all changes when no version specified', () {
      final change1 = doc.createChange(newOperation());
      final change2 = doc.createChange(newOperation());

      final changes = doc.exportChanges();
      expect(changes.length, equals(2));
      expect(changes, containsAll([change1, change2]));
    });

    test('applyChange refuses a change whose dependency it lacks', () {
      final missing = OperationId(author, HybridLogicalClock(l: 1, c: 1));
      final change = Change(
        id: OperationId(author, HybridLogicalClock(l: 1, c: 2)),
        operation: operation,
        deps: {missing},
        author: author,
      );

      expect(
        () => doc.applyChange(change),
        throwsA(isA<CausallyNotReadyException>()),
      );
      expect(doc.isEmpty, isTrue);
    });

    test('importChanges throws on changes that depend on each other', () {
      final id1 = OperationId(author, HybridLogicalClock(l: 1, c: 1));
      final id2 = OperationId(author, HybridLogicalClock(l: 1, c: 2));

      expect(
        () => doc.importChanges([
          Change(id: id1, operation: operation, deps: {id2}, author: author),
          Change(id: id2, operation: operation, deps: {id1}, author: author),
        ]),
        throwsA(isA<ChangesCycleException>()),
      );
    });

    test(
        'a change whose envelope cannot be read is kept, and reaches no '
        'handler', () {
      final unreadable = Change.fromPayloadBytes(
        id: OperationId(author, HybridLogicalClock(l: 1, c: 1)),
        deps: const {},
        author: author,
        // A type length far longer than the payload.
        payloadBytes: Uint8List.fromList([0xff, 0x01]),
      );
      final before = doc.revisionForHandler(handler.id);

      expect(doc.applyChange(unreadable), isTrue);
      expect(doc.version, {unreadable.id});
      expect(doc.revisionForHandler(handler.id), before);
    });

    test('localChanges stream emits change on createChange', () async {
      // Expect one change to be emitted
      final expectation = expectLater(
        doc.localChanges,
        emits(isA<Change>()),
      );

      // Create a change
      doc.createChange(newOperation());

      // Wait for the stream to emit
      await expectation;

      // Optional: Further verification of the emitted change
      doc.localChanges.listen(
        expectAsync1(
          (emittedChange) {
            expect(emittedChange.author, equals(author));
          },
        ),
      ); // Ensure the listener is called exactly once

      // Create another change to trigger the listener above
      doc.createChange(newOperation());
    });

    test('localChanges and updates close on dispose', () async {
      final closed = Future.wait([
        expectLater(doc.localChanges, emitsDone),
        expectLater(doc.updates, emitsDone),
      ]);

      doc.dispose();

      await closed;
    });

    group('updates stream', () {
      test(
          'emits when applyChange applies (>0),'
          ' not when no-op (<=0)', () async {
        final events = <void>[];
        final sub = doc.updates.listen((_) => events.add(null));

        // apply a new change -> should emit
        final c1 = doc.createChange(operation);
        await Future<void>.delayed(Duration.zero);
        expect(events.length, 1);

        // applying duplicate change -> no emit
        final appliedAgain = doc.applyChange(c1);
        expect(appliedAgain, isFalse);
        await Future<void>.delayed(Duration.zero);
        expect(events.length, 1);

        await sub.cancel();
      });

      test(
          'emits when importChanges applies (>0),'
          ' not when applies 0', () async {
        final events = <void>[];
        final sub = doc.updates.listen((_) => events.add(null));

        final other = CRDTDocument(peerId: PeerId.generate());
        final otherHandler = TestHandler(other);
        final otherOp = TestOperation.fromHandler(otherHandler);

        // create and import 1 change -> should emit
        final c = other.createChange(otherOp);
        final applied = doc.importChanges([c]);
        expect(applied, greaterThan(0));
        await Future<void>.delayed(Duration.zero);
        expect(events.length, 1);

        // re-import same change -> 0 applied, no emit
        final appliedAgain = doc.importChanges([c]);
        expect(appliedAgain, equals(0));
        await Future<void>.delayed(Duration.zero);
        expect(events.length, 1);

        await sub.cancel();
      });

      test('emits when importSnapshot succeeds, not when rejected', () async {
        final events = <void>[];
        final sub = doc.updates.listen((_) => events.add(null));

        // Create a newer snapshot from another document
        final other = CRDTDocument(peerId: PeerId.generate());
        final otherHandler = TestHandler(other);
        final otherOp = TestOperation.fromHandler(otherHandler);

        final oldSnapshot = other.takeSnapshot();

        other.createChange(otherOp); // make snapshot newer than empty doc
        final snapNewer = other.takeSnapshot();

        // import newer -> emit
        final imported = doc.importSnapshot(snapNewer);
        expect(imported, isTrue);
        await Future<void>.delayed(Duration.zero);
        expect(events.length, 1);

        // try import older snapshot -> no emit
        final importedOld = doc.importSnapshot(oldSnapshot);
        expect(importedOld, isFalse);
        await Future<void>.delayed(Duration.zero);
        expect(events.length, 1);

        await sub.cancel();
      });

      test('emits when mergeSnapshot is called', () async {
        final events = <void>[];
        final sub = doc.updates.listen((_) => events.add(null));

        final other = CRDTDocument(peerId: PeerId.generate());
        final otherHandler = TestHandler(other);
        final otherOp = TestOperation.fromHandler(otherHandler);
        other.createChange(otherOp);
        final snap = other.takeSnapshot();

        doc.mergeSnapshot(snap);
        await Future<void>.delayed(Duration.zero);
        expect(events.length, 1);

        await sub.cancel();
      });
    });

    group('snapshot', () {
      test('the getter is null until a snapshot, then reads the one taken', () {
        final source = CRDTDocument();
        CRDTListHandler<String>(
          source,
          'list',
          handlerType: 'CRDTListHandler<String>',
        ).insert(0, 'a');
        expect(source.snapshot, isNull);

        final taken = source.takeSnapshot();

        expect(source.snapshot!.id, taken.id);
        expect(source.snapshot!.toBytes(), taken.toBytes());
      });

      test(
          'mergeSnapshot refuses a concurrent state of the same handler, and '
          'leaves the document as it was', () {
        final mine = CRDTDocument();
        final text = CRDTFugueTextHandler(mine, 'text')..insert(0, 'AAA');
        final held = mine.takeSnapshot();
        final theirs = CRDTDocument();
        CRDTFugueTextHandler(theirs, 'text').insert(0, 'BBB');

        expect(
          () => mine.mergeSnapshot(theirs.takeSnapshot()),
          throwsA(isA<ConcurrentSnapshotException>()),
        );
        expect(mine.snapshot!.id, held.id);
        expect(text.value, 'AAA');
      });

      test('importing a snapshot advances the clock past its version vector',
          () {
        final peerId = PeerId.generate();
        // A clock ahead of the wall clock: the physical time cannot mask a
        // logical clock that restarts.
        final source = CRDTDocument(
          peerId: peerId,
          initialClock: HybridLogicalClock(
            l: DateTime.now().millisecondsSinceEpoch + 60000,
            c: 0,
          ),
        );
        CRDTListHandler<String>(
          source,
          'list',
          handlerType: 'CRDTListHandler<String>',
        )
          ..insert(0, 'a')
          ..insert(1, 'b')
          ..insert(2, 'c');
        final snapshot = source.takeSnapshot();

        // A document rebuilt from the snapshot alone has no changes to
        // advance its clock, so it would otherwise restart from zero and
        // reissue operation ids its peers already hold.
        final reloaded = CRDTDocument(peerId: peerId);
        final reloadedList = CRDTListHandler<String>(
          reloaded,
          'list',
          handlerType: 'CRDTListHandler<String>',
        );
        reloaded.importSnapshot(snapshot);
        expect(reloadedList.value, equals(['a', 'b', 'c']));

        reloadedList.insert(3, 'd');
        final change = reloaded.exportChanges().single;
        expect(change.hlc > source.getVersionVector()[peerId]!, isTrue);

        // A peer that holds the original history accepts the new change.
        final peer = CRDTDocument(peerId: PeerId.generate());
        final peerList = CRDTListHandler<String>(
          peer,
          'list',
          handlerType: 'CRDTListHandler<String>',
        );
        peer
          ..mergeSnapshot(snapshot, pruneHistory: false)
          ..importChanges([change]);
        expect(peerList.value, equals(['a', 'b', 'c', 'd']));
      });

      test('safe pruning, should conserve changes', () {
        CRDTListHandler<String>(
          doc,
          'list',
          handlerType: 'CRDTListHandler<String>',
        )
          ..insert(0, 'Hello')
          ..insert(1, 'World');

        expect(doc.exportChanges(), hasLength(2));
        doc.takeSnapshot(pruneHistory: false);
        final changes = doc.exportChanges();
        expect(changes, hasLength(2));
      });

      test('safe pruning, should garbage collect correctly', () {
        CRDTListHandler<String>(
          doc,
          'list',
          handlerType: 'CRDTListHandler<String>',
        )
          ..insert(0, 'Hello')
          ..insert(1, 'World');
        doc.takeSnapshot(pruneHistory: false);

        expect(doc.exportChanges(), hasLength(2));

        doc.garbageCollect(doc.getVersionVector());
        expect(doc.exportChanges(), hasLength(0));
      });

      test('safe pruning, should preserve history because no snapshot is taken',
          () {
        CRDTListHandler<String>(
          doc,
          'list',
          handlerType: 'CRDTListHandler<String>',
        )
          ..insert(0, 'Hello')
          ..insert(1, 'World');

        expect(doc.exportChanges(), hasLength(2));
        doc.garbageCollect(doc.getVersionVector());
        expect(doc.exportChanges(), hasLength(2));
      });

      test('safe pruning, should import correctly', () {
        CRDTListHandler<String>(
          doc,
          'list',
          handlerType: 'CRDTListHandler<String>',
        )
          ..insert(0, 'Hello')
          ..insert(1, 'World');

        expect(doc.exportChanges(), hasLength(2));
        final snapshot = doc.takeSnapshot(pruneHistory: false);
        final changes = doc.exportChanges();
        expect(changes, hasLength(2));

        final doc2 = CRDTDocument();
        final listDoc2 = CRDTListHandler<String>(
          doc2,
          'list',
          handlerType: 'CRDTListHandler<String>',
        );

        final doc3 = CRDTDocument();
        final listDoc3 = CRDTListHandler<String>(
          doc3,
          'list',
          handlerType: 'CRDTListHandler<String>',
        );

        final imported2 = doc2.import(
          changes: changes,
          pruneHistory: false,
        );
        final imported3 = doc3.import(
          snapshot: snapshot,
          changes: changes,
        );

        expect(
          imported2,
          equals(2),
          reason: 'doc2 does not import snapshot but '
              'changes contains the entire history',
        );
        expect(
          imported3,
          equals(0),
          reason: 'doc3 imports snapshot and '
              'all changes remaining consistent',
        );
        expect(doc2.exportChanges(), hasLength(2));
        expect(doc3.exportChanges(), hasLength(0));
        expect(listDoc2.value, ['Hello', 'World']);
        expect(listDoc3.value, ['Hello', 'World']);

        // import with snapshot only (no changes argument)
        final doc5 = CRDTDocument();
        CRDTListHandler<String>(
          doc5,
          'list',
          handlerType: 'CRDTListHandler<String>',
        );
        expect(doc5.import(snapshot: snapshot), equals(0));
        expect(doc5.exportChanges(), isEmpty);
      });
    });

    test('import should not accept changes already in version vector', () {
      final change1 = Change(
        id: OperationId(author, HybridLogicalClock(l: 1, c: 1)),
        operation: operation,
        deps: {},
        author: author,
      );

      final change2 = Change(
        id: OperationId(author, HybridLogicalClock(l: 1, c: 3)),
        operation: operation,
        deps: {},
        author: author,
      );

      final snapshot = Snapshot(
        id: 'id',
        versionVector: VersionVector({author: change2.hlc}),
        data: {},
      );

      final imported = doc.importSnapshot(snapshot);
      final applied = doc.importChanges([change1, change2]);

      expect(imported, isTrue);
      expect(applied, equals(0));
      expect(doc.version, isEmpty);
      expect(doc.exportChanges(), isEmpty);
    });

    test('import accept old changes not in snapshot', () {
      final author1 = PeerId.generate();
      final author2 = PeerId.generate();

      final change1 = Change(
        id: OperationId(author1, HybridLogicalClock(l: 1, c: 1)),
        operation: operation,
        deps: {},
        author: author1,
      );

      final change2 = Change(
        id: OperationId(author2, HybridLogicalClock(l: 1, c: 1)),
        operation: operation,
        deps: {},
        author: author2,
      );

      final change3 = Change(
        id: OperationId(author1, HybridLogicalClock(l: 1, c: 3)),
        operation: operation,
        deps: {},
        author: author1,
      );

      final snapshot = Snapshot(
        id: 'id',
        versionVector: VersionVector({author1: change3.hlc}),
        data: {},
      );

      expect(doc.shouldApplySnapshot(snapshot), isTrue);

      final imported = doc.importSnapshot(snapshot);
      final applied = doc.importChanges([change1, change2, change3]);

      expect(imported, isTrue);
      expect(applied, equals(1));
      expect(doc.version, equals({change2.id}));
      expect(doc.exportChanges(), containsAll([change2]));
    });

    test('should not accept snapshot not newer then current', () {
      final author1 = PeerId.generate();
      final author2 = PeerId.generate();

      final doc1 = CRDTDocument(peerId: author1);
      final handler1 = CRDTListHandler<String>(
        doc1,
        'list',
        handlerType: 'CRDTListHandler<String>',
      );

      final doc2 = CRDTDocument(peerId: author2);

      handler1
        ..insert(0, 'Hello')
        ..insert(1, 'World');

      final snapshot1 = doc1.takeSnapshot();

      handler1
        ..insert(2, ' "Dart')
        ..insert(3, 'Flutter');

      final snapshot2 = doc1.takeSnapshot();

      final imported2 = doc2.importSnapshot(snapshot2);
      expect(imported2, isTrue);

      final imported1 = doc2.importSnapshot(snapshot1);
      expect(imported1, isFalse);
      expect(doc1.importSnapshot(snapshot1), isFalse);

      // import() with an older snapshot should return -1
      final doc3 = CRDTDocument(peerId: author2);
      CRDTListHandler<String>(
        doc3,
        'list',
        handlerType: 'CRDTListHandler<String>',
      );
      doc3.importSnapshot(snapshot2);
      expect(doc3.import(snapshot: snapshot1), equals(-1));
    });

    test('should prune changes when merge snapshot is called', () {
      final author1 = PeerId.generate();
      final author2 = PeerId.generate();

      final doc1 = CRDTDocument(peerId: author1);
      final handler1 = CRDTListHandler<String>(
        doc1,
        'list',
        handlerType: 'CRDTListHandler<String>',
      );

      final doc2 = CRDTDocument(peerId: author2);
      final handler2 = CRDTListHandler<String>(
        doc2,
        'list',
        handlerType: 'CRDTListHandler<String>',
      );

      handler1
        ..insert(0, 'Hello')
        ..insert(1, 'World');

      doc2.importChanges(doc1.exportChanges());

      expect(handler2.value[0], equals('Hello'));
      expect(handler2.value[1], equals('World'));

      final snapshot = doc2.takeSnapshot();
      handler1
        ..insert(2, 'Dart')
        ..update(0, 'Hello, ');

      // should prune changes respect to the snapshot version vector
      // so the change "Hello" and "World" are pruned
      doc1.mergeSnapshot(snapshot);

      // result must be consistent also with the prune
      expect(handler1.value[0], equals('Hello, '));
      expect(handler1.value[1], equals('World'));
      expect(handler1.value[2], equals('Dart'));

      expect(doc1.exportChanges().length, equals(2));

      doc2.importChanges(doc1.exportChanges());

      expect(handler2.value[0], equals('Hello, '));
      expect(handler2.value[1], equals('World'));
      expect(handler2.value[2], equals('Dart'));
    });

    test('should prune changes when import snapshot is called', () {
      final author1 = PeerId.generate();
      final author2 = PeerId.generate();

      final doc1 = CRDTDocument(peerId: author1);
      final handler1 = CRDTListHandler<String>(
        doc1,
        'list',
        handlerType: 'CRDTListHandler<String>',
      );

      final doc2 = CRDTDocument(peerId: author2);
      final handler2 = CRDTListHandler<String>(
        doc2,
        'list',
        handlerType: 'CRDTListHandler<String>',
      );

      handler1
        ..insert(0, 'Hello')
        ..insert(1, 'World');

      doc2.importChanges(doc1.exportChanges());

      expect(handler2.value[0], equals('Hello'));
      expect(handler2.value[1], equals('World'));

      final snapshot = doc2.takeSnapshot();
      handler1
        ..insert(2, 'Dart')
        ..update(0, 'Hello, ');

      // should prune changes respect to the snapshot version vector
      // so the change "Hello" and "World" are pruned
      final imported = doc1.importSnapshot(snapshot);
      expect(imported, isTrue);

      // result must be consistent also with the prune
      expect(handler1.value[0], equals('Hello, '));
      expect(handler1.value[1], equals('World'));
      expect(handler1.value[2], equals('Dart'));

      expect(doc1.exportChanges().length, equals(2));

      doc2.importChanges(doc1.exportChanges());

      expect(handler2.value[0], equals('Hello, '));
      expect(handler2.value[1], equals('World'));
      expect(handler2.value[2], equals('Dart'));
    });

    test('a snapshot after a partial prune counts every change once', () {
      final doc = CRDTDocument();
      final list = CRDTListHandler<String>(doc, 'list', handlerType: 'list')
        ..insert(0, 'a');
      final counter = CRDTPNCounterHandler(doc, 'counter', handlerType: 'c')
        ..increment();
      final text = CRDTFugueTextHandler(doc, 'text')..insert(0, 'a');
      final older =
          (CRDTDocument()..importChanges(doc.exportChanges())).takeSnapshot();
      list.insert(1, 'b');
      counter.increment();
      text.insert(1, 'b');
      doc.importSnapshot(older);

      final restored = CRDTDocument()
        ..import(snapshot: doc.takeSnapshot(), changes: doc.exportChanges());
      expect(
        CRDTListHandler<String>(restored, 'list', handlerType: 'list').value,
        ['a', 'b'],
      );
      expect(
        CRDTPNCounterHandler(restored, 'counter', handlerType: 'c').value.units,
        2,
      );
      expect(CRDTFugueTextHandler(restored, 'text').value, 'ab');
    });

    test(
        'should accept changes whose dependencies were pruned '
        'by a snapshot', () {
      final serverDoc = CRDTDocument();
      final clientDoc = CRDTDocument();

      final serverHandler = CRDTListHandler<String>(
        serverDoc,
        'todos',
        handlerType: 'CRDTListHandler<String>',
      );
      final clientHandler = CRDTListHandler<String>(
        clientDoc,
        'todos',
        handlerType: 'CRDTListHandler<String>',
      )..insert(0, 'initial');
      serverDoc
        ..importChanges(clientDoc.exportChanges())
        // Server compacts history, removing the dependency node
        ..takeSnapshot();

      // Client goes offline and generates a change referencing
      // the pruned dependency.
      clientHandler.insert(1, 'offline');

      final pendingChanges =
          clientDoc.exportChangesNewerThan(serverDoc.getVersionVector());
      expect(pendingChanges, hasLength(1));

      expect(
        () => serverDoc.applyChange(pendingChanges.first),
        returnsNormally,
      );

      expect(serverHandler.value, clientHandler.value);
    });

    test('toString returns correct string representation', () {
      doc
        ..createChange(newOperation())
        ..createChange(newOperation());

      expect(
        doc.toString(),
        equals(
          'CRDTDocument(peerId: $author, changes: 2, version: 1 frontiers)',
        ),
      );
    });

    group('binary round-trips', () {
      test('export and import work correctly', () {
        doc
          ..createChange(newOperation())
          ..createChange(newOperation());

        final data = doc.binaryExportChanges();
        final newDoc = CRDTDocument();
        final imported = newDoc.binaryImportChanges(data);

        expect(imported, equals(2));
        expect(newDoc.version, equals(doc.version));
      });

      test('export/import v2 syncs text changes', () {
        final doc1 = CRDTDocument(peerId: PeerId.generate());
        final doc2 = CRDTDocument(peerId: PeerId.generate());

        final t1 = CRDTTextHandler(doc1, 'text');
        final t2 = CRDTTextHandler(doc2, 'text');

        t1
          ..insert(0, 'Hello')
          ..insert(5, ' World');

        final bytes = doc1.binaryExportChanges();
        final applied = doc2.binaryImportChanges(Uint8List.fromList(bytes));
        expect(applied, greaterThan(0));

        expect(t2.value, equals(t1.value));
      });

      test('export/import v2 syncs multiple handler types together', () {
        final doc1 = CRDTDocument(peerId: PeerId.generate());
        final doc2 = CRDTDocument(peerId: PeerId.generate());

        final text1 = CRDTTextHandler(doc1, 'text');
        final fugue1 = CRDTFugueTextHandler(doc1, 'fugue');
        final list1 = CRDTListHandler<String>(
          doc1,
          'list',
          handlerType: 'CRDTListHandler<String>',
        );
        final map1 = CRDTORMapHandler<String, int>(
          doc1,
          'or_map',
          handlerType: 'CRDTORMapHandler<String, int>',
        );

        final text2 = CRDTTextHandler(doc2, 'text');
        final fugue2 = CRDTFugueTextHandler(doc2, 'fugue');
        final list2 = CRDTListHandler<String>(
          doc2,
          'list',
          handlerType: 'CRDTListHandler<String>',
        );
        final map2 = CRDTORMapHandler<String, int>(
          doc2,
          'or_map',
          handlerType: 'CRDTORMapHandler<String, int>',
        );

        text1.insert(0, 'plain');
        fugue1
          ..insert(0, 'fugue')
          ..delete(1, 2)
          ..insert(0, 'Z');
        list1
          ..insert(0, 'a')
          ..insert(1, 'b');
        map1
          ..put('count', 1)
          ..put('total', 99);

        final bytes = doc1.binaryExportChanges();
        doc2.binaryImportChanges(Uint8List.fromList(bytes));

        expect(text2.value, equals(text1.value));
        expect(fugue2.value, equals(fugue1.value));
        expect(list2.value, equals(list1.value));
        expect(map2.value, equals(map1.value));
      });

      test('binaryImportChanges rejects unsupported framing version', () {
        final doc1 = CRDTDocument(peerId: PeerId.generate());
        final t1 = CRDTTextHandler(doc1, 'text')..insert(0, 'hello');

        final exported = Uint8List.fromList(doc1.binaryExportChanges());
        // Layout: "CRDTLF"(6 bytes) + version(u8) + ...
        // Corrupt the version byte to an unsupported value.
        exported[6] = 99;

        final doc2 = CRDTDocument(peerId: PeerId.generate());
        CRDTTextHandler(doc2, 'text');
        expect(
          () => doc2.binaryImportChanges(exported),
          throwsA(isA<FormatException>()),
        );
        // The original handler is untouched.
        expect(t1.value, equals('hello'));
      });

      test('binaryImportChanges rejects empty/short buffer', () {
        final doc = CRDTDocument(peerId: PeerId.generate());
        CRDTTextHandler(doc, 'text');
        expect(
          () => doc.binaryImportChanges(Uint8List(0)),
          throwsA(isA<FormatException>()),
        );
      });
    });

    group('documents consistency', () {
      late CRDTDocument serverDoc;
      late CRDTDocument clientDoc;
      late CRDTListHandler<String> serverHandler;
      late CRDTListHandler<String> clientHandler;

      setUp(() {
        serverDoc = CRDTDocument();
        clientDoc = CRDTDocument();
        serverHandler = CRDTListHandler<String>(
          serverDoc,
          'todo_list',
          handlerType: 'CRDTListHandler<String>',
        );
        clientHandler = CRDTListHandler<String>(
          clientDoc,
          'todo_list',
          handlerType: 'CRDTListHandler<String>',
        );
      });

      test('should be consistent', () {
        clientHandler.insert(0, 'Hello');

        serverDoc.importChanges(clientDoc.exportChanges());

        expect(serverHandler.value, clientHandler.value);

        clientHandler.insert(1, 'World');

        // server is behind client, server doesn't have client version
        expect(
          () => serverDoc.exportChanges(from: clientDoc.version),
          throwsA(isA<Error>()),
        );

        // client do nothing, client is ahead of server
        clientDoc.importChanges(serverDoc.exportChanges());
        expect(serverHandler.value, ['Hello']);
        expect(clientHandler.value, ['Hello', 'World']);

        // server import client changes, server is up to date
        serverDoc.importChanges(clientDoc.exportChanges());
        expect(serverHandler.value, ['Hello', 'World']);
        expect(serverHandler.value, clientHandler.value);
      });

      test('should be consistent', () {
        clientHandler.insert(0, 'Hello');
        serverDoc.importChanges(clientDoc.exportChanges());

        clientHandler.insert(1, 'World');
        final serverSnapshot = serverDoc.takeSnapshot();

        clientDoc.importChanges(serverDoc.exportChanges());
        final snapshotImported = clientDoc.importSnapshot(serverSnapshot);

        expect(snapshotImported, isTrue);
        expect(serverHandler.value, ['Hello']);
        expect(clientHandler.value, ['Hello', 'World']);
        expect(clientDoc.exportChanges().length, 1);

        clientDoc.mergeSnapshot(serverSnapshot);
        expect(clientDoc.exportChanges().length, 1);

        // server import client changes, server is up to date
        final changesImportedCount =
            serverDoc.importChanges(clientDoc.exportChanges());
        expect(changesImportedCount, 1);

        expect(serverHandler.value, ['Hello', 'World']);
        expect(serverHandler.value, clientHandler.value);
      });

      test('should be consistent', () {
        clientHandler.insert(0, 'Hello');
        serverDoc.importChanges(clientDoc.exportChanges());

        clientHandler.insert(1, 'World');
        final serverSnapshot = serverDoc.takeSnapshot();

        expect(
          clientDoc.import(
            snapshot: serverSnapshot,
            changes: serverDoc.exportChanges(),
          ),
          equals(0),
        );

        expect(
          clientDoc.import(
            snapshot: serverSnapshot,
            changes: serverDoc.exportChanges(),
            merge: true,
          ),
          equals(0),
        );

        expect(clientDoc.exportChanges().length, 1);
        final changesImportedCount =
            serverDoc.importChanges(clientDoc.exportChanges());
        expect(changesImportedCount, 1);

        expect(serverHandler.value, ['Hello', 'World']);
        expect(serverHandler.value, clientHandler.value);
      });

      test('should be consistent', () {
        clientHandler.insert(0, 'Hello');
        serverDoc.importChanges(clientDoc.exportChanges());

        clientHandler.insert(1, 'World');
        serverHandler.insert(1, 'All');

        expect(
          () => serverDoc.exportChanges(from: clientDoc.version),
          throwsA(isA<Error>()),
        );
        expect(
          () => clientDoc.exportChanges(from: serverDoc.version),
          throwsA(isA<Error>()),
        );

        expect(
          clientDoc.import(changes: serverDoc.exportChanges()),
          equals(1),
        );

        expect(
          serverDoc.import(changes: clientDoc.exportChanges()),
          equals(1),
        );

        expect(serverHandler.value, unorderedEquals(['Hello', 'World', 'All']));
        expect(serverHandler.value, clientHandler.value);
      });
    });

    group('handlers', () {
      test('a tag declared with other formats throws', () {
        doc.register(
          HandlerSpec<TestHandler>(
            'kind',
            (doc, id) => TestHandler(doc, id: id, handlerType: 'kind'),
            formats: const HandlerFormats(
              operationKinds: {
                OperationType.kindInsert,
                OperationType.kindDelete,
              },
              blobVersions: BlobVersionRange.single(1),
            ),
          ),
        );

        expect(
          () => TestHandler(doc, id: 'h', handlerType: 'kind'),
          throwsA(isA<HandlerAlreadyRegisteredException>()),
        );
        expect(doc.registeredHandlers, isNot(contains('h')));
      });

      test('opening an open id with other formats throws', () {
        TestHandler(doc, id: 'h', handlerType: 'kind');
        final other = HandlerSpec<TestHandler>(
          'kind',
          (doc, id) => TestHandler(doc, id: id, handlerType: 'kind'),
          formats: const HandlerFormats(
            operationKinds: {OperationType.kindDelete},
            blobVersions: BlobVersionRange.single(1),
          ),
        );

        expect(
          () => doc.handler(other, 'h'),
          throwsA(isA<HandlerAlreadyRegisteredException>()),
        );
      });

      test('should throw on double registration', () {
        expect(doc.registeredHandlers, contains('test-handler'));
        expect(
          () {
            return TestHandler(doc);
          },
          throwsA(isA<HandlerAlreadyRegisteredException>()),
        );
      });

      test('registeredHandlers is one map until a handler opens or closes', () {
        final before = doc.registeredHandlers;
        expect(identical(doc.registeredHandlers, before), isTrue);

        final added = CRDTFugueTextHandler(doc, 'added');
        final opened = doc.registeredHandlers;
        expect(opened.keys, [...before.keys, 'added']);

        doc.deleteHandler(added);
        expect(identical(doc.registeredHandlers, opened), isFalse);
        expect(doc.registeredHandlers.keys, before.keys);
      });

      group('revision', () {
        test('grows on local edits and on imported changes', () {
          final a = CRDTDocument(peerId: PeerId.generate());
          final listA = CRDTListHandler<String>(
            a,
            'x',
            handlerType: 'CRDTListHandler<String>',
          );
          expect(a.revisionForHandler('x'), 0);

          listA
            ..insert(0, 'a')
            ..insert(1, 'b');
          final afterLocal = a.revisionForHandler('x');
          expect(afterLocal, greaterThan(0));

          // A remote peer edits the same handler id; importing its changes
          // bumps the revision too.
          final b = CRDTDocument(peerId: PeerId.generate());
          CRDTListHandler<String>(
            b,
            'x',
            handlerType: 'CRDTListHandler<String>',
          ).insert(0, 'c');
          a.importChanges(b.exportChanges());
          expect(a.revisionForHandler('x'), greaterThan(afterLocal));
        });

        test('is unaffected by an unrelated handler', () {
          final a = CRDTDocument(peerId: PeerId.generate());
          CRDTListHandler<String>(
            a,
            'x',
            handlerType: 'CRDTListHandler<String>',
          );
          final listY = CRDTListHandler<String>(
            a,
            'y',
            handlerType: 'CRDTListHandler<String>',
          )..insert(0, 'y0');

          expect(a.revisionForHandler('x'), 0);
          final y1 = a.revisionForHandler('y');
          expect(y1, greaterThan(0));
          listY.insert(1, 'y1');
          expect(a.revisionForHandler('x'), 0); // still unaffected
          expect(a.revisionForHandler('y'), greaterThan(y1));
        });

        test(
          'a snapshot import can change a handler value while its change count '
          'stays constant — revisionForHandler catches it',
          () {
            // Peer B edits handler "x" and snapshots it.
            final b = CRDTDocument(peerId: PeerId.generate());
            CRDTListHandler<String>(
              b,
              'x',
              handlerType: 'CRDTListHandler<String>',
            ).insert(0, 'a');
            final snapshot = b.takeSnapshot();

            // Peer A registers "x" but never edits it: zero changes for "x".
            final a = CRDTDocument(peerId: PeerId.generate());
            final listA = CRDTListHandler<String>(
              a,
              'x',
              handlerType: 'CRDTListHandler<String>',
            );
            expect(listA.value, isEmpty);
            expect(a.changeCountForHandler('x'), 0);
            expect(a.revisionForHandler('x'), 0);

            // Importing the snapshot changes the value...
            expect(a.importSnapshot(snapshot), isTrue);
            expect(listA.value, ['a']);
            // ...the change count is unchanged (nothing was added)...
            expect(a.changeCountForHandler('x'), 0);
            // ...but the revision grew: a reactive binding sees the update.
            expect(a.revisionForHandler('x'), greaterThan(0));
          },
        );

        test('mergeSnapshot bumps only the handlers carried by the snapshot',
            () {
          final a = CRDTDocument(peerId: PeerId.generate());
          CRDTListHandler<String>(
            a,
            'x',
            handlerType: 'CRDTListHandler<String>',
          );
          CRDTListHandler<String>(
            a,
            'y',
            handlerType: 'CRDTListHandler<String>',
          );

          final b = CRDTDocument(peerId: PeerId.generate());
          CRDTListHandler<String>(
            b,
            'x',
            handlerType: 'CRDTListHandler<String>',
          ).insert(0, 'z');

          a.mergeSnapshot(b.takeSnapshot(), pruneHistory: false);
          expect(a.revisionForHandler('x'), greaterThan(0));
          expect(a.revisionForHandler('y'), 0);
        });

        test('takeSnapshot does not bump: observable state is unchanged', () {
          final a = CRDTDocument(peerId: PeerId.generate());
          CRDTListHandler<String>(
            a,
            'x',
            handlerType: 'CRDTListHandler<String>',
          ).insert(0, 'a');

          final before = a.revisionForHandler('x');
          a.takeSnapshot(pruneHistory: false);
          expect(a.revisionForHandler('x'), before);
        });

        test('never decreases when history pruning shrinks the change count',
            () {
          final a = CRDTDocument(peerId: PeerId.generate());
          final listA = CRDTListHandler<String>(
            a,
            'x',
            handlerType: 'CRDTListHandler<String>',
          )
            ..insert(0, 'a')
            ..insert(1, 'b');

          final countBefore = a.changeCountForHandler('x');
          final revBefore = a.revisionForHandler('x');
          expect(countBefore, greaterThan(0));

          // Pruning removes the handler's changes from the store...
          a.takeSnapshot();
          expect(a.changeCountForHandler('x'), lessThan(countBefore));
          // ...but the revision is monotonic, so a reactive binding cannot be
          // fooled by the count winding back (ABA).
          expect(a.revisionForHandler('x'), revBefore);

          listA.insert(2, 'c');
          expect(a.revisionForHandler('x'), greaterThan(revBefore));
        });
      });

      // `registerOperation` commits the operation in a `finally`, so it lands
      // in the change store whatever the undo capture does. The fold into the
      // handler cache has to be just as certain: a handler that skipped one
      // would answer with a state its own history does not describe, for good.
      test('folds the operation into the cache even when the capture throws',
          () {
        final doc = CRDTDocument(peerId: PeerId.generate());
        final map = _ThrowingInvertMapHandler(doc, 'map');
        CRDTUndoManager(doc).track(map);

        map.armed = true;
        expect(() => map.set('a', '1'), throwsStateError);

        // What the document says about itself, read back from its own history.
        final replay = CRDTDocument(peerId: PeerId.generate());
        final replayed = CRDTMapHandler<String>(
          replay,
          'map',
          handlerType: 'CRDTMapHandler<String>',
        );
        replay.importChanges(doc.exportChanges());

        expect(replayed.value, {'a': '1'}, reason: 'the write did land');
        expect(map.value, replayed.value);
      });
    });

    group('transaction', () {
      test('runInTransaction batches updates and notifies only once', () async {
        final events = <void>[];
        final sub = doc.updates.listen((_) => events.add(null));
        final listHandler = CRDTListHandler<String>(
          doc,
          'tx-list',
          handlerType: 'CRDTListHandler<String>',
        );

        // Multiple operations within a transaction should emit a single update
        doc.runInTransaction<void>(() {
          listHandler
            ..insert(0, 'a')
            ..insert(1, 'b')
            ..insert(2, 'c');
        });

        await Future<void>.delayed(Duration.zero);
        expect(events.length, 1);

        await sub.cancel();
      });

      test('runInTransaction batches import + handler ops and emits once',
          () async {
        final events = <void>[];
        final sub = doc.updates.listen((_) => events.add(null));
        final listHandler = CRDTListHandler<String>(
          doc,
          'tx-list-2',
          handlerType: 'CRDTListHandler<String>',
        );

        // Prepare another document with a change and a snapshot
        final otherDocument = CRDTDocument(peerId: PeerId.generate());
        final otherHandler = TestHandler(otherDocument);
        final otherOp = TestOperation.fromHandler(otherHandler);
        final otherSnap = otherDocument.takeSnapshot();
        final otherChange = otherDocument.createChange(otherOp);
        expect(otherChange, isNotNull);

        // Batch import + a couple of local handler ops in a single transaction
        doc.runInTransaction<void>(() {
          final imported1 = doc.importSnapshot(otherSnap);
          expect(imported1, isTrue);

          final applied = doc.importChanges([otherChange]);
          expect(applied, greaterThan(0));

          listHandler
            ..insert(0, 'hello')
            ..insert(1, 'world');
        });

        await Future<void>.delayed(Duration.zero);
        // Only one update despite multiple operations inside the transaction
        expect(events.length, 1);

        await sub.cancel();
      });

      test(
        'runInTransaction batches import '
        '+ handler ops '
        '+ local changes and emits once',
        () async {
          final events = <void>[];
          final sub = doc.updates.listen((_) => events.add(null));
          final listHandler = CRDTListHandler<String>(
            doc,
            'tx-list',
            handlerType: 'CRDTListHandler<String>',
          );

          // Prepare another document with a change and a snapshot
          final otherDocument = CRDTDocument(peerId: PeerId.generate());
          final otherHandler = TestHandler(otherDocument);
          final otherOp = TestOperation.fromHandler(otherHandler);
          final otherSnap = otherDocument.takeSnapshot();
          final otherChange = otherDocument.createChange(otherOp);
          expect(otherChange, isNotNull);

          // Create a local handler for generating local changes
          final localHandler = TestHandler(doc, id: 'other-local-handler');

          // Batch import + handler ops + local changes in a single transaction
          doc.runInTransaction<void>(() {
            // Import snapshot and changes from other document
            final imported1 = doc.importSnapshot(otherSnap);
            expect(imported1, isTrue);

            final applied = doc.importChanges([otherChange]);
            expect(applied, greaterThan(0));

            // Perform handler operations
            listHandler
              ..insert(0, 'hello')
              ..insert(1, 'world');

            // Create and apply local changes
            final localOp = TestOperation.fromHandler(localHandler);
            final localChange = doc.createChange(localOp);
            expect(localChange, isNotNull);
          });

          await Future<void>.delayed(Duration.zero);
          // Only one update despite multiple operations inside the transaction
          expect(events.length, 1);

          await sub.cancel();
        },
      );

      test(
          'should compound during transaction and emit compacted local changes',
          () async {
        final events = <void>[];
        final localChanges = <Change>[];

        doc.updates.listen((_) => events.add(null));
        doc.localChanges.listen(localChanges.add);

        final textHandler = CRDTTextHandler(doc, 'text');

        doc.runInTransaction<void>(() {
          textHandler
            ..insert(0, 'Hello')
            ..insert(5, ' World')
            ..delete(6, 5)
            ..insert(6, 'Dart!');
        });

        await Future<void>.delayed(Duration.zero);
        expect(events.length, 1);
        expect(localChanges.length, 1);
        expect(textHandler.value, 'Hello Dart!');
      });
    });

    group('dispose', () {
      test('should set isDisposed', () {
        expect(doc.isDisposed, isFalse);
        doc.dispose();
        expect(doc.isDisposed, isTrue);
      });
      test('dispose should be idempotent', () {
        expect(() => doc.dispose(), returnsNormally);
        expect(
          () => doc.dispose(),
          returnsNormally,
          reason: 'should be idempotent, second call should do nothing',
        );
      });

      test('"write" operations should throw when the document is disposed', () {
        final doc2 = CRDTDocument();
        CRDTListHandler<String>(
          doc2,
          'list',
          handlerType: 'CRDTListHandler<String>',
        )
          ..insert(0, 'Hello')
          ..insert(1, 'World');
        final doc2Changes = doc2.exportChanges();
        final doc2BinaryChanges = doc2.binaryExportChanges();
        final doc2Snap = doc2.takeSnapshot();

        final list = CRDTListHandler<String>(
          doc,
          'list',
          handlerType: 'CRDTListHandler<String>',
        );
        doc.dispose();

        expect(
          () => list.insert(0, 'Hello'),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => doc.binaryImportChanges(doc2BinaryChanges),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => doc.import(changes: doc2Changes, snapshot: doc2Snap),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => doc.importChanges(doc2Changes),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => doc.mergeSnapshot(doc2Snap),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => doc.importSnapshot(doc2Snap),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => doc.createChange(operation),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => doc.takeSnapshot(),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => doc.applyChange(
            Change(
              author: author,
              id: OperationId(author, HybridLogicalClock(l: 1, c: 1)),
              operation: TestOperation.fromHandler(list),
              deps: {},
            ),
          ),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => doc.runInTransaction<void>(() {
            list.insert(0, 'Hello');
          }),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => CRDTListHandler<String>(
            doc,
            'second-list',
            handlerType: 'CRDTListHandler<String>',
          ),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => doc.prepareMutation(),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => doc.registerOperation(operation),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          () => doc.garbageCollect(doc2.getVersionVector()),
          throwsA(isA<DocumentDisposedException>()),
        );
        expect(
          doc.reconstruct,
          throwsA(isA<DocumentDisposedException>()),
        );
      });
    });
  });

  group('takeSnapshot of handlers this document has not opened', () {
    final listSpec = CRDTListHandler.spec<String>('list');
    late CRDTDocument writer;
    late CRDTListHandler<String> list;

    setUp(() {
      writer = CRDTDocument(peerId: PeerId.generate());
      list = writer.handler(listSpec, 'list')..insert(0, 'a');
    });

    List<String> readOn(CRDTDocument document) =>
        document.handler(listSpec, 'list').value;

    test('a document that opens no handler keeps their changes in it', () {
      final server = CRDTDocument()..importChanges(writer.exportChanges());

      final snapshot = server.takeSnapshot();

      expect(server.exportChanges(), isEmpty);
      expect(readOn(CRDTDocument()..importSnapshot(snapshot)), ['a']);
    });

    test('an imported blob survives the next snapshot', () {
      final relay = CRDTDocument()..importSnapshot(writer.takeSnapshot());

      final snapshot = relay.takeSnapshot();

      expect(snapshot.data.keys, contains('list'));
      expect(readOn(CRDTDocument()..importSnapshot(snapshot)), ['a']);
    });

    test('a closed handler of a kind it knows is folded into a blob', () {
      final peer = CRDTDocument()
        ..register(listSpec)
        ..importSnapshot(writer.takeSnapshot(pruneHistory: false));
      list.insert(1, 'b');
      peer.importChanges(writer.exportChanges());

      final snapshot = peer.takeSnapshot();

      expect(snapshot.data, isNot(contains(SnapshotRecords.unfoldedKey)));
      expect(peer.registeredHandlers, isEmpty);
      expect(readOn(CRDTDocument()..importSnapshot(snapshot)), ['a', 'b']);
    });

    test('children of an open container are written and stay closed', () {
      CRDTDocument treeReader() => CRDTDocument()
        ..register(listSpec)
        ..register(CRDTMapRefHandler.spec)
        ..register(CRDTListRefHandler.spec)
        ..register(CRDTFugueTextHandler.spec);
      final root = CRDTMapRefHandler(writer, 'root');
      final chapters = root.child('chapters', CRDTListRefHandler.spec);
      final title = root.child('title', CRDTFugueTextHandler.spec)
        ..insert(0, 'Doc');
      final intro = chapters.insertChild(0, CRDTFugueTextHandler.spec)
        ..insert(0, 'Intro');
      root.child('empty', CRDTFugueTextHandler.spec);
      final peer = treeReader()..importChanges(writer.exportChanges());
      peer.handler(CRDTMapRefHandler.spec, 'root').value;

      final snapshot = peer.takeSnapshot();

      expect(peer.registeredHandlers.keys, ['root']);
      expect(
        snapshot.data.keys,
        containsAll([chapters.id, title.id, intro.id]),
      );
      expect(snapshot.data, isNot(contains(SnapshotRecords.unfoldedKey)));
      expect(
        (treeReader()..importSnapshot(snapshot))
            .handler(CRDTMapRefHandler.spec, 'root')
            .resolved,
        root.resolved,
      );
    });

    test('changes it cannot fold ride on, until a peer that can folds them',
        () {
      final relay = CRDTDocument()
        ..importSnapshot(writer.takeSnapshot(pruneHistory: false));
      list.insert(1, 'b');
      relay
        ..importChanges(writer.exportChanges())
        ..takeSnapshot();
      list.insert(2, 'c');
      relay.importChanges(writer.exportChanges());

      final carried = relay.takeSnapshot();
      final folder = CRDTDocument()
        ..register(listSpec)
        ..importSnapshot(carried);
      final folded = folder.takeSnapshot();

      expect(readOn(CRDTDocument()..importSnapshot(carried)), list.value);
      expect(folded.data, isNot(contains(SnapshotRecords.unfoldedKey)));
      expect(readOn(CRDTDocument()..importSnapshot(folded)), list.value);
    });

    test('a handler that arrives between two snapshots is in the second', () {
      final server = CRDTDocument()
        ..importChanges(writer.exportChanges())
        ..takeSnapshot(pruneHistory: false);
      final otherSpec = CRDTListHandler.spec<String>('o');
      writer.handler(otherSpec, 'o').insert(0, 'z');
      server.importChanges(writer.exportChanges());

      final reader = CRDTDocument()..importSnapshot(server.takeSnapshot());

      expect(readOn(reader), ['a']);
      expect(reader.handler(otherSpec, 'o').value, ['z']);
    });

    test('a handler known only from carried changes moves its revision', () {
      final server = CRDTDocument()..importChanges(writer.exportChanges());
      final reader = CRDTDocument();
      final before = reader.revisionForHandler('list');

      reader.importSnapshot(server.takeSnapshot());

      expect(reader.revisionForHandler('list'), greaterThan(before));
    });

    test('a merge keeps the blob and the carried changes of one side', () {
      final withBlob = CRDTDocument()
        ..importSnapshot(writer.takeSnapshot(pruneHistory: false));
      list.insert(1, 'b');
      final server = CRDTDocument()..importChanges(writer.exportChanges());

      withBlob.mergeSnapshot(server.takeSnapshot());

      expect(readOn(withBlob), ['a', 'b']);
    });

    test('concurrent snapshots carrying different handlers merge whole', () {
      final otherSpec = CRDTListHandler.spec<String>('other');
      final otherWriter = CRDTDocument(peerId: PeerId.generate());
      otherWriter.handler(otherSpec, 'other').insert(0, 'z');
      final right = CRDTDocument()..importChanges(otherWriter.exportChanges());
      final left = CRDTDocument()
        ..importChanges(writer.exportChanges())
        ..takeSnapshot()
        ..mergeSnapshot(right.takeSnapshot());

      expect(readOn(left), ['a']);
      expect(left.handler(otherSpec, 'other').value, ['z']);
    });

    test('reconstruct opens a handler known only from carried changes', () {
      final server = CRDTDocument()..importChanges(writer.exportChanges());
      final reader = CRDTDocument()
        ..register(listSpec)
        ..importSnapshot(server.takeSnapshot())
        ..reconstruct();

      expect(reader.registeredHandlers.keys, ['list']);
    });

    test('an imported snapshot without the handler leaves it nothing to lose',
        () {
      final server = CRDTDocument()
        ..importChanges(writer.exportChanges())
        ..takeSnapshot(pruneHistory: false);
      final taken = writer.takeSnapshot(pruneHistory: false);
      // A snapshot that covers the changes of `list` and holds nothing for it,
      // as a build from before this fix writes.
      server.importSnapshot(
        Snapshot(
          id: 'without-list',
          versionVector: taken.versionVector,
          data: {
            for (final entry in taken.data.entries)
              if (entry.key != 'list') entry.key: entry.value,
          },
        ),
        pruneHistory: false,
      );

      final snapshot = server.takeSnapshot();

      expect(readOn(CRDTDocument()..importSnapshot(snapshot)), ['a']);
    });

    test('concurrent snapshots on one blob keep the wider carried changes', () {
      final base = writer.takeSnapshot(pruneHistory: false);
      final relay = CRDTDocument()..importSnapshot(base, pruneHistory: false);
      list.insert(1, 'b');
      relay.importChanges(writer.exportChanges());
      final client = CRDTDocument(peerId: PeerId.generate())
        ..importSnapshot(base, pruneHistory: false);
      final notes = CRDTListHandler.spec<String>('notes');
      client.handler(notes, 'notes').insert(0, 'n');

      relay
        ..takeSnapshot()
        ..mergeSnapshot(client.takeSnapshot());

      expect(readOn(relay), ['a', 'b']);
      expect(relay.handler(notes, 'notes').value, ['n']);
    });

    test(
        'an unfolded index this build cannot read leaves the document as it '
        'was', () {
      final reader = CRDTDocument(peerId: PeerId.generate());
      final list = CRDTListHandler<String>(reader, 'list', handlerType: 'l')
        ..insert(0, 'a');
      final held = reader.takeSnapshot();
      final newer = Snapshot(
        id: 'newer-index',
        versionVector: held.versionVector.merged(
          VersionVector({PeerId.generate(): HybridLogicalClock(l: 1, c: 0)}),
        ),
        data: {
          ...held.data,
          SnapshotRecords.unfoldedKey: Uint8List.fromList([2, 0]),
        },
      );

      expect(() => reader.importSnapshot(newer), throwsFormatException);
      expect(() => reader.mergeSnapshot(newer), throwsFormatException);
      expect(
        () => CRDTDocument().mergeSnapshot(newer),
        throwsFormatException,
      );

      expect(reader.snapshot!.id, held.id);
      expect(list.value, ['a']);
      expect(reader.takeSnapshot, returnsNormally);
    });

    group('an unfolded entry this build cannot read', () {
      final otherSpec = CRDTListHandler.spec<String>('other');
      late Snapshot unreadable;

      setUp(() {
        writer.handler(otherSpec, 'other').insert(0, 'z');
        final carried = (CRDTDocument()..importChanges(writer.exportChanges()))
            .takeSnapshot();
        // As a newer build would write it: an entry version this one lacks.
        unreadable = Snapshot(
          id: 'newer-entry',
          versionVector: carried.versionVector,
          data: {
            ...carried.data,
            SnapshotRecords.unfoldedKey: SnapshotRecords.encodeUnfolded({
              ...SnapshotRecords.unfoldedEntriesOf(carried),
              'other': Uint8List.fromList([99]),
            }),
          },
        );
      });

      test('fails the reads of its own handler only', () {
        final reader = CRDTDocument()..importSnapshot(unreadable);

        expect(readOn(reader), ['a']);
        expect(
          () => reader.handler(otherSpec, 'other').value,
          throwsFormatException,
        );
        expect(reader.revisionForHandler('other'), greaterThan(0));
        expect(reader.reconstruct, returnsNormally);
      });

      test('cannot be compared, so a concurrent merge refuses it', () {
        final otherWriter = CRDTDocument(peerId: PeerId.generate());
        otherWriter.handler(otherSpec, 'other').insert(0, 'w');
        final right = (CRDTDocument()
              ..importChanges(otherWriter.exportChanges()))
            .takeSnapshot();
        final left = CRDTDocument()..importSnapshot(unreadable);

        expect(
          () => left.mergeSnapshot(right),
          throwsA(isA<ConcurrentSnapshotException>()),
        );
      });

      test('rides on as it is when nothing new reached its handler', () {
        final relay = CRDTDocument()..importSnapshot(unreadable);

        final snapshot = relay.takeSnapshot();

        expect(
          SnapshotRecords.unfoldedEntriesOf(snapshot)['other'],
          [99],
        );
      });

      test('fails takeSnapshot once its handler gets new changes', () {
        final relay = CRDTDocument()..importSnapshot(unreadable);
        writer.handler(otherSpec, 'other').insert(1, 'y');
        relay.importChanges(writer.exportChanges());

        expect(
          relay.takeSnapshot,
          throwsA(
            isA<FormatException>()
                .having((e) => e.message, 'message', contains('other')),
          ),
        );
      });
    });

    test('a concurrent merge keeps the carried changes of both sides', () {
      final left = CRDTDocument()..importChanges(writer.exportChanges());
      final otherWriter = CRDTDocument(peerId: PeerId.generate());
      otherWriter.handler(listSpec, 'list').insert(0, 'z');
      final right = CRDTDocument()..importChanges(otherWriter.exportChanges());
      final leftSnapshot = left.takeSnapshot();
      final rightSnapshot = right.takeSnapshot();

      left.mergeSnapshot(rightSnapshot);
      right.mergeSnapshot(leftSnapshot);

      expect(
        left.snapshot!.data[SnapshotRecords.unfoldedKey],
        right.snapshot!.data[SnapshotRecords.unfoldedKey],
      );
      expect(
        readOn(CRDTDocument()..importSnapshot(left.snapshot!)),
        unorderedEquals(['a', 'z']),
      );
    });

    test(
        'a concurrent merge puts carried changes on the blob of the other side',
        () {
      final folder = CRDTDocument(peerId: PeerId.generate())
        ..importChanges(writer.exportChanges());
      folder.handler(listSpec, 'list').insert(1, 'b');
      final otherWriter = CRDTDocument(peerId: PeerId.generate());
      otherWriter.handler(listSpec, 'list').insert(0, 'z');
      final carrier = CRDTDocument()
        ..importChanges(writer.exportChanges())
        ..importChanges(otherWriter.exportChanges());
      final carried = carrier.takeSnapshot();

      folder
        ..takeSnapshot()
        ..mergeSnapshot(carried);

      expect(
        readOn(CRDTDocument()..importSnapshot(folder.snapshot!)),
        unorderedEquals(['a', 'b', 'z']),
      );
    });
  });

  // The text "BA", where B is the left child of A: version 1 does not say it.
  group('a Fugue blob of version 1', () {
    final author = PeerId.parse('00000000-0000-4000-8000-000000000001');
    final blob1 = Uint8List.fromList([
      1, // version
      2, // 2 runs
      1, ...author.toUint8List(), 1, 1, 1, 1, 66,
      1, ...author.toUint8List(), 0, 1, 1, 1, 65,
      0, 0, // no stamps
      1, ...author.toUint8List(), 1, // floor
    ]);
    late CRDTDocument history;

    setUp(() {
      history = CRDTDocument(peerId: author);
      CRDTFugueTextHandler(history, 't')
        ..insert(0, 'A')
        ..insert(0, 'B');
    });

    CRDTDocument fromBlob1() => CRDTDocument()
      ..importSnapshot(
        Snapshot(
          id: 'v1',
          versionVector: history.getVersionVector(),
          data: {'t': blob1},
        ),
      );

    test('is written as version 2 by the next snapshot, edits included', () {
      final doc = fromBlob1();
      final text = CRDTFugueTextHandler(doc, 't')
        ..insert(1, 'xy')
        ..delete(0, 1);

      final snapshot = doc.takeSnapshot();

      expect(snapshot.data['t']!.first, 2);
      expect(text.value, 'xyA');
      final reloaded = CRDTDocument()..importSnapshot(snapshot);
      expect(CRDTFugueTextHandler(reloaded, 't').value, 'xyA');
    });

    test('rides on next to a version 2 blob while its handler is closed', () {
      final doc = fromBlob1();
      CRDTFugueTextHandler(doc, 'open').insert(0, 'new');

      final snapshot = doc.takeSnapshot();

      expect(snapshot.data['t'], blob1);
      expect(snapshot.data['open']!.first, 2);
      final reloaded = CRDTDocument()..importSnapshot(snapshot);
      expect(CRDTFugueTextHandler(reloaded, 't').value, 'BA');
      expect(CRDTFugueTextHandler(reloaded, 'open').value, 'new');
    });

    test('merges with a concurrent snapshot only when both know the links', () {
      final other = CRDTDocument()..importChanges(history.exportChanges());
      CRDTFugueTextHandler(other, 't');
      CRDTFugueTextHandler(other, 'b').insert(0, 'b');
      final theirs = other.takeSnapshot();

      ({CRDTDocument doc, CRDTFugueTextHandler text, Snapshot held}) compacted(
        CRDTDocument doc,
      ) {
        final text = CRDTFugueTextHandler(doc, 't');
        CRDTFugueTextHandler(doc, 'a').insert(0, 'a');
        return (doc: doc, text: text, held: doc.takeSnapshot());
      }

      final flat = compacted(fromBlob1());
      expect(flat.held.data['t']!.first, 2);
      expect(theirs.data['t']!.first, 2);
      expect(
        () => flat.doc.mergeSnapshot(theirs),
        throwsA(isA<ConcurrentSnapshotException>()),
      );
      expect(flat.doc.snapshot!.id, flat.held.id);
      expect(flat.text.value, 'BA');

      final linked = compacted(
        CRDTDocument()..importChanges(history.exportChanges()),
      );
      linked.doc.mergeSnapshot(theirs);
      expect(linked.text.value, 'BA');
      expect(CRDTFugueTextHandler(linked.doc, 'b').value, 'b');
    });
  });

  group('CRDTDocument.deleteHandler', () {
    late CRDTDocument doc;
    late CRDTMapRefHandler root;
    late CRDTListRefHandler chapters;
    late CRDTFugueTextHandler title;

    setUp(() {
      doc = CRDTDocument(peerId: PeerId.generate());
      root = CRDTMapRefHandler(doc, 'root');
      chapters = root.child('chapters', CRDTListRefHandler.spec);
      title = chapters.insertChild(0, CRDTFugueTextHandler.spec)
        ..insert(0, 'Intro');
    });

    test('deletes the handler and its whole subtree', () {
      doc.deleteHandler(chapters);

      expect(chapters.isDeleted, isTrue);
      expect(title.isDeleted, isTrue);
      expect(root.isDeleted, isFalse);
      expect(doc.registeredHandlers.keys, ['root']);
      expect(doc.roots(), [root]);
      expect(root.resolved, isEmpty);
      expect(root.getRef('chapters'), isNull);
    });

    test('a deleted id can be neither written, opened nor built', () {
      doc.deleteHandler(title);

      expect(
        () => title.insert(0, 'x'),
        throwsA(isA<HandlerDeletedException>()),
      );
      expect(
        () => doc.handler(CRDTFugueTextHandler.spec, title.id),
        throwsA(
          isA<HandlerDeletedException>()
              .having((e) => e.handlerId, 'handlerId', title.id),
        ),
      );
      expect(
        () => CRDTFugueTextHandler(doc, title.id),
        throwsA(isA<HandlerDeletedException>()),
      );
      expect(doc.resolveHandler(HandlerRef.of(title)), isNull);
    });

    test('ends the delta stream of the deleted handler', () async {
      final done = expectLater(title.watch(), emitsThrough(emitsDone));

      doc.deleteHandler(title);

      await done;
    });

    test('deleting twice, or a cycle, terminates and writes once', () {
      final loop = CRDTMapRefHandler(doc, doc.newHandlerId());
      loop.setRef('self', loop);
      final changes = doc.exportChanges().length;

      doc
        ..deleteHandler(loop)
        ..deleteHandler(loop);

      expect(loop.isDeleted, isTrue);
      expect(doc.exportChanges().length, changes + 1);
    });

    test('a delete moves its revision and those of its containers', () {
      final rootRevision = doc.revisionForHandler(root.id);
      final chaptersRevision = doc.revisionForHandler(chapters.id);
      final titleRevision = doc.revisionForHandler(title.id);

      doc.deleteHandler(title);

      expect(doc.revisionForHandler(title.id), greaterThan(titleRevision));
      expect(
        doc.revisionForHandler(chapters.id),
        greaterThan(chaptersRevision),
      );
      expect(doc.revisionForHandler(root.id), rootRevision);
    });

    test('a delete reads only the containers changed since the last one', () {
      final untouched = _CountingMapRefHandler(doc, 'untouched')
        ..setRef('title', title);
      final edited = _CountingMapRefHandler(doc, 'edited')
        ..child('kept', CRDTFugueTextHandler.spec);
      doc.deleteHandler(CRDTFugueTextHandler(doc, doc.newHandlerId()));
      final reads = untouched.childRefsReads;
      final added = edited.child('added', CRDTFugueTextHandler.spec);
      final revision = doc.revisionForHandler(edited.id);

      doc.deleteHandler(added);

      expect(untouched.childRefsReads, reads);
      expect(doc.revisionForHandler(edited.id), greaterThan(revision));
    });

    test('a child shared by two parents is deleted for both', () {
      final other = CRDTMapRefHandler(doc, 'other')..setRef('title', title);

      doc.deleteHandler(chapters);

      expect(other.resolved, isEmpty);
      expect(other.childRefs(), isEmpty);
      expect(other.value.keys, ['title']);
    });

    test('child() makes a new child where a deleted one was', () {
      final old = root.child('chapters', CRDTListRefHandler.spec);
      doc.deleteHandler(old);

      final fresh = root.child('chapters', CRDTListRefHandler.spec);

      expect(fresh.id, isNot(old.id));
      expect(root.resolved, {'chapters': <Object?>[]});
    });

    test('refuses the reserved id and a handler of another document', () {
      const reserved = 'crdt_lf/deleted-handlers';
      // Opens the registry: the reserved id must stay out of reach even then.
      doc.deleteHandler(title);

      expect(
        () => CRDTFugueTextHandler(doc, reserved),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => CRDTORSetHandler<String>(doc, reserved, handlerType: reserved),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => doc.handler(CRDTORSetHandler.spec<String>(reserved), reserved),
        throwsA(isA<ArgumentError>()),
      );
      expect(doc.resolveHandler(const HandlerRef(reserved, reserved)), isNull);
      expect(
        () => doc.deleteHandlerRef(const HandlerRef(reserved, reserved)),
        throwsA(isA<ArgumentError>()),
      );
      final stranger = CRDTFugueTextHandler(CRDTDocument(), 'stranger');
      expect(
        () => doc.deleteHandler(stranger),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('a document that deletes nothing snapshots as before', () {
      final snapshot = doc.takeSnapshot();

      expect(snapshot.data.containsKey('crdt_lf/deleted-handlers'), isFalse);
    });

    test('every document says it reads the deletes', () {
      const registry = 'crdt_lf/deleted-handlers';
      doc.deleteHandler(title);
      final needed = doc.describeDataRequirements()[registry]!;
      final reads = CRDTDocument().describeBuildCapabilities();

      expect(
        reads.byHandlerType,
        CRDTDocument.builtInCapabilities.byHandlerType,
      );
      expect(
        reads[registry]!.operationKinds,
        containsAll(needed.operationKinds),
      );
    });

    test('a peer closes what an imported change deletes', () async {
      final peer = CRDTDocument(peerId: PeerId.generate())
        ..register(CRDTListRefHandler.spec)
        ..register(CRDTFugueTextHandler.spec)
        ..importChanges(doc.exportChanges());
      final peerRoot = peer.handler(CRDTMapRefHandler.spec, 'root');
      final peerTitle = peer.handler(CRDTFugueTextHandler.spec, title.id);
      expect(peerTitle.value, 'Intro');
      final done = expectLater(peerTitle.watch(), emitsThrough(emitsDone));

      doc.deleteHandler(chapters);
      for (final change in doc.exportChanges()) {
        peer.applyChange(change);
      }

      expect(peerTitle.isDeleted, isTrue);
      expect(peerRoot.resolved, isEmpty);
      await done;
    });

    test('removeChild deletes a child whose kind this peer cannot build', () {
      final server = CRDTDocument(peerId: PeerId.generate())
        ..importChanges(doc.exportChanges());

      server.handler(CRDTMapRefHandler.spec, 'root').removeChild('chapters');
      // The server cannot read the list, so it cannot reach its children.
      expect(server.isDeleted(title.id), isFalse);

      doc.importChanges(server.exportChanges());
      server.importChanges(doc.exportChanges());

      expect(chapters.isDeleted, isTrue);
      expect(root.resolved, isEmpty);
      // This peer reads the list, and deletes its children for everyone.
      expect(title.isDeleted, isTrue);
      expect(server.isDeleted(title.id), isTrue);
    });

    test('a child added concurrently to a deleted container is deleted', () {
      final peer = CRDTDocument(peerId: PeerId.generate())
        ..importChanges(doc.exportChanges());
      final added = peer
          .handler(CRDTListRefHandler.spec, chapters.id)
          .insertChild(1, CRDTFugueTextHandler.spec)
        ..insert(0, 'Outro');

      root.removeChild('chapters');
      doc.importChanges(peer.exportChanges());
      peer.importChanges(doc.exportChanges());
      doc.importChanges(peer.exportChanges());

      for (final document in [doc, peer]) {
        expect(document.isDeleted(added.id), isTrue);
        expect(document.roots().map((h) => h.id), isNot(contains(added.id)));
        expect(document.takeSnapshot().data.containsKey(added.id), isFalse);
      }
    });

    test('a child that reaches a deleted container late is deleted on import',
        () {
      final peer = CRDTDocument(peerId: PeerId.generate())
        ..importChanges(doc.exportChanges());
      final added = peer
          .handler(CRDTListRefHandler.spec, chapters.id)
          .insertChild(1, CRDTFugueTextHandler.spec);

      root.removeChild('chapters');
      doc
        ..takeSnapshot()
        ..importChanges(peer.exportChanges());

      expect(doc.isDeleted(added.id), isTrue);
      final snapshot = doc.takeSnapshot(pruneHistory: false);
      expect(snapshot.data.containsKey(added.id), isFalse);
      peer.importChanges(doc.exportChanges());
      expect(added.isDeleted, isTrue);
    });

    test('a child added concurrently is deleted through a snapshot', () {
      final peer = CRDTDocument(peerId: PeerId.generate())
        ..importChanges(doc.exportChanges());
      final added = peer
          .handler(CRDTListRefHandler.spec, chapters.id)
          .insertChild(1, CRDTFugueTextHandler.spec);

      root.removeChild('chapters');
      peer.import(snapshot: doc.takeSnapshot(), merge: true);

      expect(added.isDeleted, isTrue);
      doc.importChanges(peer.exportChanges());
      expect(doc.isDeleted(added.id), isTrue);
    });

    test('a late change this build cannot read leaves takeSnapshot working',
        () {
      final frontier = doc.exportChanges().last.id;
      final newer = PeerId.generate();
      doc
        ..deleteHandler(chapters)
        ..applyChange(
          Change.fromPayloadBytes(
            id: OperationId(newer, HybridLogicalClock(l: 1, c: 0)),
            deps: {frontier},
            author: newer,
            payloadBytes: OperationEnvelopeCodec.encode(
              handlerType: chapters.handlerType,
              handlerId: chapters.id,
              kind: OperationType.maxKind,
              body: Uint8List(0),
            ),
          ),
        );

      expect(doc.takeSnapshot, returnsNormally);
    });

    test('a peer with no handler open learns the deletes it imports', () {
      doc.deleteHandler(title);

      final server = CRDTDocument(peerId: PeerId.generate())
        ..importChanges(doc.exportChanges());

      expect(server.isDeleted(title.id), isTrue);
      expect(server.registeredHandlers, isEmpty);
    });

    test('a delete wins over a concurrent edit', () {
      final peer = CRDTDocument(peerId: PeerId.generate())
        ..register(CRDTListRefHandler.spec)
        ..register(CRDTFugueTextHandler.spec)
        ..importChanges(doc.exportChanges());
      final peerRoot = peer.handler(CRDTMapRefHandler.spec, 'root');
      final peerTitle = peer.handler(CRDTFugueTextHandler.spec, title.id);

      doc.deleteHandler(title);
      final deletedRevision = doc.revisionForHandler(title.id);
      peerTitle.insert(5, '!');

      doc.importChanges(peer.exportChanges());
      peer.importChanges(doc.exportChanges());

      // The edit reaches no handler: the deleted one is closed.
      expect(doc.revisionForHandler(title.id), deletedRevision);
      expect(doc.isDeleted(title.id), isTrue);
      expect(peer.isDeleted(title.id), isTrue);
      expect(root.resolved, {
        'chapters': [null],
      });
      expect(peerRoot.resolved, root.resolved);

      // The changes of the deleted handler are still in the log.
      peer.reconstruct();
      expect(peer.registeredHandlers.containsKey(title.id), isFalse);
    });

    test('a snapshot drops the deleted handlers, and carries the deletes', () {
      doc.deleteHandler(chapters);

      final snapshot = doc.takeSnapshot();

      expect(snapshot.data.containsKey(chapters.id), isFalse);
      expect(snapshot.data.containsKey(title.id), isFalse);
      expect(doc.changeCountForHandler(title.id), 0);
      // The tagless OR-set layout: a delete is never removed, so it needs none.
      expect(
        doc
            .describeDataRequirements()['crdt_lf/deleted-handlers']!
            .blobVersions,
        const BlobVersionRange.single(1),
      );

      final peer = CRDTDocument(peerId: PeerId.generate())
        ..importSnapshot(snapshot);
      expect(peer.isDeleted(title.id), isTrue);
      final merged = CRDTDocument(peerId: PeerId.generate())
        ..mergeSnapshot(snapshot);
      expect(merged.isDeleted(chapters.id), isTrue);
    });

    test('concurrent snapshots merge the deletes of both peers', () {
      final notes = CRDTFugueTextHandler(doc, 'notes')..insert(0, 'n');
      final other = CRDTDocument(peerId: PeerId.generate())
        ..importChanges(doc.exportChanges())
        ..handler(CRDTMapRefHandler.spec, root.id)
        ..handler(CRDTListRefHandler.spec, chapters.id);
      other.deleteHandler(other.handler(CRDTFugueTextHandler.spec, notes.id));
      doc.deleteHandler(title);
      final mine = doc.takeSnapshot();
      final theirs = other.takeSnapshot();

      doc.mergeSnapshot(theirs);
      other.mergeSnapshot(mine);

      const registry = 'crdt_lf/deleted-handlers';
      expect(doc.snapshot!.data[registry], other.snapshot!.data[registry]);
      final fresh = CRDTDocument(peerId: PeerId.generate())
        ..importSnapshot(doc.snapshot!);
      expect(fresh.isDeleted(title.id), isTrue);
      expect(fresh.isDeleted(notes.id), isTrue);
    });

    test('an undo manager forgets the steps of a deleted handler', () {
      final undo = CRDTUndoManager(doc)..track(title);
      title.insert(5, '!');
      expect(undo.canUndo, isTrue);

      doc.deleteHandler(title);

      expect(undo.canUndo, isFalse);
    });

    test('a delete in the transaction that edited the handler leaves no step',
        () {
      final undo = CRDTUndoManager(doc)..track(title);

      doc.runInTransaction(() {
        title.insert(5, '!');
        doc.deleteHandler(title);
      });

      expect(undo.canUndo, isFalse);
      expect(doc.isDeleted(title.id), isTrue);
    });

    test('undoing a removeChildAt brings the reference, not the child', () {
      final undo = CRDTUndoManager(doc)..track(chapters);

      chapters.removeChildAt(0);
      undo.undo();

      expect(chapters.value, [HandlerRef.of(title)]);
      expect(chapters.resolved, [null]);
    });
  });

  group('debug names', () {
    test('a document keeps its debug name', () {
      final doc = CRDTDocument(debugName: 'notes');
      expect(doc.debugName, 'notes');
      doc.debugName = null;
      expect(doc.debugName, isNull);
      expect(CRDTDocument().debugName, isNull);
    });

    test('a handler debug name is kept by id, open or not', () {
      final doc = CRDTDocument();
      final text = CRDTTextHandler(doc, 'text')..debugName = 'title';
      expect(text.debugName, 'title');
      expect(doc.handlerDebugName('text'), 'title');

      doc.setHandlerDebugName('closed', 'body');
      expect(doc.handlerDebugName('closed'), 'body');

      text.debugName = null;
      expect(doc.handlerDebugName('text'), isNull);
    });
  });

  group('handler caches', () {
    test('an untouched handler keeps its cache while others change', () {
      final source = CRDTDocument(peerId: PeerId.generate());
      final doc = CRDTDocument(peerId: PeerId.generate());
      final untouched = CRDTMapHandler<int>(doc, 'untouched', handlerType: 'm')
        ..set('k', 1);
      final local = CRDTMapHandler<int>(doc, 'local', handlerType: 'm');
      final remote = CRDTMapHandler<int>(source, 'remote', handlerType: 'm');
      untouched.value;
      final cached = untouched.cachedState;

      for (var i = 0; i < 1000; i++) {
        local.set('k', i);
        remote.set('k', i);
        doc.applyChange(source.exportChanges().last);
      }
      doc.importChanges(source.exportChanges());

      expect(identical(untouched.cachedState, cached), isTrue);
    });

    test('a prune that moves the frontiers drops every cache', () {
      final doc = CRDTDocument(peerId: PeerId.generate());
      final map = CRDTMapHandler<int>(doc, 'map', handlerType: 'm')
        ..set('k', 1);
      expect(map.value, {'k': 1});

      doc.takeSnapshot();

      expect(map.cachedState, isNull);
      expect(map.value, {'k': 1});
    });
  });
}

/// A map handler whose [invert] fails on demand, to show what the document
/// does with an operation whose undo capture throws.
///
/// It keeps the type tag of the handler it extends, so its changes decode into
/// an ordinary [CRDTMapHandler] on the other side.
final class _ThrowingInvertMapHandler extends CRDTMapHandler<String> {
  // It borrows CRDTMapHandler's own tag, which is what makes its changes decode
  // as an ordinary map on the other side.
  _ThrowingInvertMapHandler(CRDTDocument super.doc, super.id)
      : super(handlerType: 'CRDTMapHandler<String>');

  /// Whether the next [invert] throws.
  bool armed = false;

  @override
  List<Operation> invert(Operation operation) {
    if (armed) {
      throw StateError('cannot invert');
    }
    return super.invert(operation);
  }
}

final class _CountingMapRefHandler extends CRDTMapRefHandler {
  _CountingMapRefHandler(super.doc, super.id);

  int childRefsReads = 0;

  @override
  Iterable<HandlerRef> childRefs() {
    childRefsReads++;
    return super.childRefs();
  }
}
