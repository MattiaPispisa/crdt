// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:hlc_dart/hlc_dart.dart';
import 'package:test/test.dart';

import '../../helpers/frozen_value.dart';
import '../conformance/handler_conformance.dart';

void main() {
  runHandlerConformanceTests(
    spec: CRDTFugueMovableListHandler.spec<String>(
      'CRDTFugueMovableListHandler<String>',
    ),
    read: (list) => List.of(list.value),
    edit: (list, random, token) {
      final length = list.length;
      // A move needs a place other than the one the element holds.
      switch (length == 0 ? 0 : random.nextInt(length < 2 ? 3 : 4)) {
        case 0:
          list.insert(random.nextInt(length + 1), token);
        case 1:
          list.delete(random.nextInt(length), random.nextInt(3) + 1);
        case 2:
          list.update(random.nextInt(length), token);
        case _:
          final from = random.nextInt(length);
          list.move(from, (from + 1 + random.nextInt(length - 1)) % length);
      }
    },
  );

  group('CRDTFugueMovableListHandler', () {
    test('operations expose their fields via toPayload', () {
      final doc = CRDTDocument(
        peerId: PeerId.parse('37f1ec87-6ea5-430b-a627-a6b92b56a02d'),
      );
      final list = CRDTFugueMovableListHandler<int>(
        doc,
        'list',
        handlerType: 'ints',
      )
        ..insertAll(0, [1, 2])
        ..move(0, 2)
        ..update(0, 3)
        ..delete(0);
      final payloads = [for (final op in list.operations()) op.toPayload()];
      final insertItems = payloads[0]['items'] as List;
      final identity = (insertItems.first as Map)['identity'];

      expect(payloads[0], containsPair('leftOrigin', 'null'));
      expect(insertItems.map((item) => (item as Map)['value']), [1, 2]);
      expect(insertItems.first, containsPair('position', isA<String>()));
      expect(payloads[1], containsPair('identity', identity));
      expect(payloads[1].keys, containsAll(['newPosition', 'rightOrigin']));
      final second = (insertItems.last as Map)['identity'];
      expect(payloads[2]['items'], [
        {'identity': second, 'value': 3},
      ]);
      expect(payloads[3]['items'], [second]);
    });

    test('value is frozen until the next change', () {
      final doc = CRDTDocument();
      final list = CRDTFugueMovableListHandler<int>(
        doc,
        'frozen',
        handlerType: 'frozen',
      )..insert(0, 1);

      expectFrozenValue<List<int>>(
        read: () => list.value,
        edit: (value) => value.add(2),
        write: () => list.insert(0, 3),
      );
    });

    test('basic insert / update / delete', () {
      final doc = CRDTDocument(
        peerId: PeerId.parse('37f1ec87-6ea5-430b-a627-a6b92b56a02d'),
      );
      final list = CRDTFugueMovableListHandler<String>(
        doc,
        'list',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )
        ..insert(0, 'Hello')
        ..insert(1, 'World')
        ..insert(2, '!');

      expect(list.value, equals(['Hello', 'World', '!']));
      expect(list.length, equals(3));
      expect(list[1], equals('World'));

      list.update(1, 'Brave');
      expect(list.value, equals(['Hello', 'Brave', '!']));

      list.delete(0);
      expect(list.value, equals(['Brave', '!']));
    });

    test('cached value matches a replay whatever order changes arrive in', () {
      PeerId peer(int n) =>
          PeerId.parse('00000000-0000-4000-8000-00000000000$n');
      (CRDTDocument, CRDTFugueMovableListHandler<String>) replica(int n) {
        final doc = CRDTDocument(documentId: 'doc', peerId: peer(n));
        final list = CRDTFugueMovableListHandler<String>(
          doc,
          'l',
          handlerType: 'CRDTFugueMovableListHandler<String>',
        );
        return (doc, list);
      }

      // The two moves leave 'a' and 'b' in slots of one run.
      final (seed, seedList) = replica(1);
      seedList
        ..insertAll(0, ['a', 'b'])
        ..move(0, 1)
        ..move(0, 1)
        ..insert(2, 'c');
      final history = seed.exportChanges();

      List<Change> concurrent(
        int n,
        void Function(CRDTFugueMovableListHandler<String> list) edit,
      ) {
        final (doc, list) = replica(n);
        doc.importChanges(history);
        edit(list);
        return doc.exportChanges(fromVersionVector: seed.getVersionVector());
      }

      // Between 'a' and 'c', with 'b' gone: the right origin is not the next
      // slot of the tree.
      final y = concurrent(
        2,
        (list) => list
          ..delete(1)
          ..insert(1, 'y'),
      );
      // Between 'a' and 'b': cuts the run.
      final z = concurrent(3, (list) => list.insert(1, 'z'));

      for (final order in [
        [y, z],
        [z, y],
      ]) {
        final (doc, list) = replica(4);
        doc.importChanges(history);
        for (final changes in order) {
          // A read keeps the cache alive, so the import advances it.
          list.value;
          doc.importChanges(changes);
        }
        final cached = List.of(list.value);
        list.invalidateCache();

        expect(cached, equals(['a', 'z', 'y', 'c']));
        expect(list.value, equals(cached));
      }
    });

    test('single-element move within the same document', () {
      final doc = CRDTDocument(
        peerId: PeerId.parse('45ee6b65-b393-40b7-9755-8b66dc7d0518'),
      );
      final list = CRDTFugueMovableListHandler<String>(
        doc,
        'todo',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )
        ..insert(0, 'buy milk')
        ..insert(1, 'water plants')
        ..insert(2, 'phone joe')
        // Move "phone joe" (index 2) to the head.
        ..move(2, 0);
      expect(list.value, equals(['phone joe', 'buy milk', 'water plants']));

      // Move it back to the tail.
      list.move(0, 2);
      expect(list.value, equals(['buy milk', 'water plants', 'phone joe']));

      // Moving the same item to the same position is a no-op.
      list.move(1, 1);
      expect(list.value, equals(['buy milk', 'water plants', 'phone joe']));

      // Out-of-range moves are no-ops.
      list.move(5, 0);
      expect(list.value, equals(['buy milk', 'water plants', 'phone joe']));
    });

    test('move out-of-range "to" clamps to the end', () {
      final doc = CRDTDocument(
        peerId: PeerId.parse('45ee6b65-b393-40b7-9755-8b66dc7d0518'),
      );
      final list = CRDTFugueMovableListHandler<String>(
        doc,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )
        ..insert(0, 'a')
        ..insert(1, 'b')
        ..insert(2, 'c')
        ..move(0, 99);

      expect(list.value, equals(['b', 'c', 'a']));
    });

    test(
      'concurrent moves of the SAME element converge (LWW, no duplication)',
      () {
        // This is the canonical scenario from Kleppmann's paper (Figure 3):
        // both replicas move "phone joe" to a different destination; one of
        // the destinations must win, no duplication.
        final docA = CRDTDocument(
          peerId: PeerId.parse('45ee6b65-b393-40b7-9755-8b66dc7d0518'),
        );
        final docB = CRDTDocument(
          peerId: PeerId.parse('a90dfced-cbf0-4a49-9c64-f5b7b62fdc18'),
        );
        final a = CRDTFugueMovableListHandler<String>(
          docA,
          'l',
          handlerType: 'CRDTFugueMovableListHandler<String>',
        )
          ..insert(0, 'buy milk')
          ..insert(1, 'water plants')
          ..insert(2, 'phone joe');

        // Sync initial state to B.
        final b = CRDTFugueMovableListHandler<String>(
          docB,
          'l',
          handlerType: 'CRDTFugueMovableListHandler<String>',
        );
        docB.importChanges(docA.exportChanges());
        expect(b.value, equals(['buy milk', 'water plants', 'phone joe']));

        // Concurrent moves of the SAME element to DIFFERENT positions.
        a.move(2, 0); // A: phone joe → index 0
        b.move(2, 1); // B: phone joe → index 1

        // Cross-sync.
        final aChanges = docA.exportChanges();
        final bChanges = docB.exportChanges();
        docA.importChanges(bChanges);
        docB.importChanges(aChanges);

        // Both replicas converge.
        expect(a.value, equals(b.value));
        // Exactly one occurrence of the moved element.
        expect(a.value.where((v) => v == 'phone joe').length, equals(1));
        expect(a.value.length, equals(3));
      },
    );

    test('concurrent moves of DIFFERENT elements both apply', () {
      final docA = CRDTDocument(
        peerId: PeerId.parse('45ee6b65-b393-40b7-9755-8b66dc7d0518'),
      );
      final docB = CRDTDocument(
        peerId: PeerId.parse('a90dfced-cbf0-4a49-9c64-f5b7b62fdc18'),
      );
      final a = CRDTFugueMovableListHandler<String>(
        docA,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )
        ..insert(0, 'a')
        ..insert(1, 'b')
        ..insert(2, 'c')
        ..insert(3, 'd');

      final b = CRDTFugueMovableListHandler<String>(
        docB,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      );
      docB.importChanges(docA.exportChanges());

      a.move(0, 3); // a → end on A: ['b','c','d','a']
      b.move(3, 0); // d → head on B: ['d','a','b','c']

      docA.importChanges(docB.exportChanges());
      docB.importChanges(docA.exportChanges());

      expect(a.value, equals(b.value));
      // Both 'a' and 'd' must still be present exactly once.
      expect(a.value.where((v) => v == 'a').length, equals(1));
      expect(a.value.where((v) => v == 'd').length, equals(1));
      expect(a.value.length, equals(4));
    });

    test('delete and concurrent move: deleted element stays gone', () {
      final docA = CRDTDocument(
        peerId: PeerId.parse('45ee6b65-b393-40b7-9755-8b66dc7d0518'),
      );
      final docB = CRDTDocument(
        peerId: PeerId.parse('a90dfced-cbf0-4a49-9c64-f5b7b62fdc18'),
      );
      final a = CRDTFugueMovableListHandler<String>(
        docA,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )
        ..insert(0, 'x')
        ..insert(1, 'y')
        ..insert(2, 'z');

      final b = CRDTFugueMovableListHandler<String>(
        docB,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      );
      docB.importChanges(docA.exportChanges());

      a.delete(1); // delete y on A
      b.move(1, 0); // move y to front on B

      docA.importChanges(docB.exportChanges());
      docB.importChanges(docA.exportChanges());

      expect(a.value, equals(b.value));
      expect(a.value.contains('y'), isFalse);
    });

    test('update LWW wins', () {
      final docA = CRDTDocument(
        peerId: PeerId.parse('45ee6b65-b393-40b7-9755-8b66dc7d0518'),
      );
      final docB = CRDTDocument(
        peerId: PeerId.parse('a90dfced-cbf0-4a49-9c64-f5b7b62fdc18'),
      );
      final a = CRDTFugueMovableListHandler<String>(
        docA,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )..insert(0, 'a');
      final b = CRDTFugueMovableListHandler<String>(
        docB,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      );
      docB.importChanges(docA.exportChanges());

      a.update(0, 'A');
      b.update(0, 'A2');

      final aChanges = docA.exportChanges();
      final bChanges = docB.exportChanges();
      docA.importChanges(bChanges);
      docB.importChanges(aChanges);

      expect(a.value, equals(b.value));
      // Exactly one element; value is one of the candidates.
      expect(a.value, hasLength(1));
      expect(['A', 'A2'], contains(a.value.first));
    });

    test('Fugue interleaving: concurrent inserts at same anchor', () {
      // Both peers insert a chunk at the start. Fugue keeps each peer's run
      // contiguous in the merged result, regardless of HLC ordering.
      final docA = CRDTDocument(
        peerId: PeerId.parse('00000000-0000-4000-8000-000000000001'),
      );
      final docB = CRDTDocument(
        peerId: PeerId.parse('ffffffff-ffff-4fff-bfff-ffffffffffff'),
      );
      final a = CRDTFugueMovableListHandler<String>(
        docA,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )
        ..insert(0, 'A1')
        ..insert(1, 'A2');
      final b = CRDTFugueMovableListHandler<String>(
        docB,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )
        ..insert(0, 'B1')
        ..insert(1, 'B2');

      docA.importChanges(docB.exportChanges());
      docB.importChanges(docA.exportChanges());

      expect(a.value, equals(b.value));
      // Each peer's run must remain contiguous.
      final merged = a.value;
      final aRun = merged.indexOf('A1');
      final aRun2 = merged.indexOf('A2');
      final bRun = merged.indexOf('B1');
      final bRun2 = merged.indexOf('B2');
      expect(aRun2, equals(aRun + 1));
      expect(bRun2, equals(bRun + 1));
    });

    test('insertAll inserts a contiguous run with Fugue non-interleaving', () {
      // Two peers both run an `insertAll` at the same anchor; each peer's
      // batch must stay contiguous in the merged result.
      final docA = CRDTDocument(
        peerId: PeerId.parse('00000000-0000-4000-8000-000000000001'),
      );
      final docB = CRDTDocument(
        peerId: PeerId.parse('ffffffff-ffff-4fff-bfff-ffffffffffff'),
      );
      final a = CRDTFugueMovableListHandler<String>(
        docA,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )..insertAll(0, ['A1', 'A2', 'A3']);
      final b = CRDTFugueMovableListHandler<String>(
        docB,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )..insertAll(0, ['B1', 'B2', 'B3']);

      docA.importChanges(docB.exportChanges());
      docB.importChanges(docA.exportChanges());

      expect(a.value, equals(b.value));
      final merged = a.value;
      // Each batch run must remain consecutive.
      final aStart = merged.indexOf('A1');
      final bStart = merged.indexOf('B1');
      expect(merged.sublist(aStart, aStart + 3), equals(['A1', 'A2', 'A3']));
      expect(merged.sublist(bStart, bStart + 3), equals(['B1', 'B2', 'B3']));
      // …and the whole batch travels in a single change.
      expect(docA.exportChanges().length, equals(2));
    });

    test('insertAll with empty iterable is a no-op', () {
      final doc = CRDTDocument(peerId: PeerId.generate());
      final list = CRDTFugueMovableListHandler<String>(
        doc,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )..insertAll(0, const <String>[]);
      expect(list.value, isEmpty);
      expect(doc.exportChanges(), isEmpty);
    });

    test('delete(index, count) removes a contiguous range in one op', () {
      final doc = CRDTDocument(peerId: PeerId.generate());
      final list = CRDTFugueMovableListHandler<String>(
        doc,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )..insertAll(0, ['a', 'b', 'c', 'd', 'e']);
      final beforeChangesCount = doc.exportChanges().length;

      list.delete(1, 3); // remove b, c, d
      expect(list.value, equals(['a', 'e']));

      // The whole range removal must produce exactly one change.
      expect(doc.exportChanges().length, equals(beforeChangesCount + 1));
    });

    test('delete(index, count) clamps to the end of the visible list', () {
      final doc = CRDTDocument(peerId: PeerId.generate());
      final list = CRDTFugueMovableListHandler<String>(
        doc,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )
        ..insertAll(0, ['a', 'b', 'c'])
        ..delete(1, 99);
      expect(list.value, equals(['a']));
    });

    test('delete with non-positive count is a no-op', () {
      final doc = CRDTDocument(peerId: PeerId.generate());
      final list = CRDTFugueMovableListHandler<String>(
        doc,
        'l',
        handlerType: 'CRDTFugueMovableListHandler<String>',
      )..insertAll(0, ['a', 'b']);
      final before = doc.exportChanges().length;
      list
        ..delete(0, 0)
        ..delete(0, -1);
      expect(list.value, equals(['a', 'b']));
      expect(doc.exportChanges().length, equals(before));
    });

    test('a delete beats a concurrent move and update, in every order', () {
      // Pinned: a move and an update that share a clock are settled by the
      // peer, so a generated id would make the result depend on the run.
      final peers = [
        PeerId.parse('00000000-0000-4000-8000-00000000000a'),
        PeerId.parse('00000000-0000-4000-8000-00000000000b'),
        PeerId.parse('00000000-0000-4000-8000-00000000000c'),
      ];
      CRDTFugueMovableListHandler<String> open(CRDTDocument doc) =>
          CRDTFugueMovableListHandler<String>(
            doc,
            'list',
            handlerType: 'CRDTFugueMovableListHandler<String>',
          );

      final seed = CRDTDocument(peerId: peers[0]);
      open(seed).insertAll(0, ['a', 'b', 'c']);
      final history = seed.exportChanges();

      Change concurrent(
        int peer,
        void Function(CRDTFugueMovableListHandler<String> list) edit,
      ) {
        final doc = CRDTDocument(peerId: peers[peer]);
        final list = open(doc);
        doc.importChanges(history);
        edit(list);
        return doc.exportChanges().where((c) => !history.contains(c)).single;
      }

      final changes = [
        concurrent(0, (list) => list.delete(1)),
        concurrent(1, (list) => list.update(1, 'B')),
        concurrent(2, (list) => list.move(1, 0)),
      ];

      for (final order in const [
        [0, 1, 2],
        [0, 2, 1],
        [1, 0, 2],
        [1, 2, 0],
        [2, 0, 1],
        [2, 1, 0],
      ]) {
        final doc = CRDTDocument(peerId: peers[0]);
        final list = open(doc);
        doc.importChanges(history);
        for (final index in order) {
          doc.importChanges([changes[index]]);
        }
        expect(list.value, equals(['a', 'c']), reason: 'order $order');
      }
    });

    group('snapshot', () {
      final spec = CRDTFugueMovableListHandler.spec<String>('list');
      final peerA = PeerId.parse('00000000-0000-4000-8000-00000000000a');
      final peerB = PeerId.parse('00000000-0000-4000-8000-00000000000b');

      List<int> element(PeerId peer, int counter) =>
          FugueElementID(peer, counter).toBytes();
      List<int> stamp(PeerId peer, int c) =>
          OperationId(peer, HybridLogicalClock(l: 0x800000000000, c: c))
              .toUint8List();
      List<int> clock(int c) =>
          HybridLogicalClock(l: 0x800000000000, c: c).toUint8List();

      CRDTFugueMovableListHandler<String> load(List<int> blob) {
        final doc = CRDTDocument(peerId: peerA)
          ..importSnapshot(
            Snapshot(
              id: 'loaded',
              versionVector: VersionVector({}),
              data: {'list': Uint8List.fromList(blob)},
            ),
          );
        return doc.handler(spec, 'list');
      }

      // [d, C, a]: A moved 'a' to the end, then 'b', and deleted 'b'. Then B
      // wrote 'd' and 'C'. An id is a peer index and a counter.
      final blob = [
        2, // version
        2, ...peerA.toUint8List(), ...peerB.toUint8List(), // peer table
        4, // 4 runs
        0, 1, 1, 0, // placement: opens the sequence
        0, // hidden: 'a' moved away
        0, 3, 1, 0, // placement: right child of the one before
        0, // hidden: 'b' moved away
        1, 1, 1, 9, // placement: left child of element 3
        1, // visible
        1, 0, 1, ...clock(9), 1, ...clock(9), 3, 34, 100, 34, // "d"
        0, 5, 3, 6, // placement: right child of element 1
        3, // 0b011: the last slot of 'b', which was deleted, is hidden
        0, 4, 0, ...clock(1), 1, ...clock(11), 3, 34, 67, 34, // "C"
        0, 0, 0, ...clock(3), 0, ...clock(1), 3, 34, 97, 34, // "a"
        2, ...peerA.toUint8List(), 7, ...peerB.toUint8List(), 1, // floor
      ];

      test('writes every slot, and only the visible elements', () {
        CRDTDocument open(PeerId peer) => CRDTDocument(
              peerId: peer,
              initialClock: HybridLogicalClock(l: 0x800000000000, c: 0),
            );
        final a = open(peerA);
        a.handler(spec, 'list')
          ..insertAll(0, ['a', 'b', 'c'])
          ..move(0, 2)
          ..move(0, 2)
          ..delete(2);
        final doc = open(peerB)..importChanges(a.exportChanges());
        final list = doc.handler(spec, 'list')
          ..insert(0, 'd')
          ..update(1, 'C');

        expect(list.value, ['d', 'C', 'a']);
        expect(doc.takeSnapshot().data['list'], blob);
      });

      test('reads back its own blob, and knows every id in it', () {
        final list = load(blob);

        expect(list.value, ['d', 'C', 'a']);
        expect(list.knownElementIds().toSet(), {
          for (final counter in [1, 3, 5, 6, 7, 4, 0])
            FugueElementID(peerA, counter),
          for (final counter in [1, 0]) FugueElementID(peerB, counter),
        });
        expect(list.getSnapshotState(), blob);
      });

      // Bytes a release wrote. A inserted a, b, c, moved c first and deleted
      // a; then B wrote C over c and appended d.
      test('reads a version 1 blob', () {
        final list = load([
          1, // version
          3, // 3 elements
          ...element(peerB, 4), ...element(peerB, 6),
          ...stamp(peerB, 3), ...stamp(peerA, 7), 3, 34, 67, 34,
          ...element(peerB, 2), ...element(peerB, 3),
          ...stamp(peerB, 1), ...stamp(peerB, 1), 3, 34, 98, 34,
          ...element(peerA, 0), ...element(peerA, 1),
          ...stamp(peerA, 9), ...stamp(peerA, 9), 3, 34, 100, 34,
          2, ...peerB.toUint8List(), 6, ...peerA.toUint8List(), 1, // floor
        ]);

        expect(list.value, ['C', 'b', 'd']);
        expect(list.elementIdFloorForSnapshot(), {peerA: 1, peerB: 6});
        expect(list.getSnapshotState(), [
          2, // version
          2, ...peerA.toUint8List(), ...peerB.toUint8List(), // peer table
          3, // 3 runs, each the right child of the one before
          1, 6, 1, 0, 1, //
          1, 4, 1, ...clock(3), 0, ...clock(7), 3, 34, 67, 34,
          1, 3, 1, 0, 1, //
          1, 2, 1, ...clock(1), 1, ...clock(1), 3, 34, 98, 34,
          0, 1, 1, 0, 1, //
          0, 0, 0, ...clock(9), 0, ...clock(9), 3, 34, 100, 34,
          2, ...peerA.toUint8List(), 1, ...peerB.toUint8List(), 6, // floor
        ]);
      });

      group('refuses', () {
        // The table of most cases holds peer A only, so index 1 is outside.
        List<int> slot(
          int counter, {
          int peer = 0,
          int placement = 0,
          int identityPeer = 0,
          int? identity,
          int positionPeer = 0,
          int valuePeer = 0,
        }) =>
            [
              peer, counter, 1, placement, 1, //
              identityPeer, identity ?? counter - 1,
              positionPeer, ...clock(1), valuePeer, ...clock(1), //
              3, 34, 97, 34,
            ];
        List<int> version2(List<List<int>> slots, {List<PeerId>? peers}) => [
              2,
              (peers ??= [peerA]).length,
              ...peers.expand((peer) => peer.toUint8List()),
              slots.length,
              ...slots.expand((slot) => slot),
              0, // floor
            ];
        const outsideTable = 'peer outside the table';
        const tableOrder = 'peers out of order';
        final cases = <String, (List<int>, String)>{
          'links that contradict the sequence': (
            version2([slot(1), slot(3, placement: 3)]),
            'contradict the sequence',
          ),
          'a slot id that repeats': (
            version2([slot(1), slot(1, identity: 2)]),
            'element id repeated',
          ),
          'a visible identity that repeats': (
            version2([slot(1), slot(3, identity: 0)]),
            'identity repeated',
          ),
          'a slot id with a peer outside the table': (
            version2([slot(1, peer: 1)]),
            outsideTable,
          ),
          'an identity with a peer outside the table': (
            version2([slot(1, identityPeer: 1)]),
            outsideTable,
          ),
          'a position stamp with a peer outside the table': (
            version2([slot(1, positionPeer: 1)]),
            outsideTable,
          ),
          'a value stamp with a peer outside the table': (
            version2([slot(1, valuePeer: 1)]),
            outsideTable,
          ),
          'a peer table in descending order': (
            version2([slot(1)], peers: [peerB, peerA]),
            tableOrder,
          ),
          'a peer table that repeats a peer': (
            version2([slot(1)], peers: [peerA, peerA]),
            tableOrder,
          ),
          'a version 1 element without an identity': (
            [1, 1, 0],
            'null id',
          ),
        };
        for (final MapEntry(key: name, value: (bytes, message))
            in cases.entries) {
          test(name, () {
            expect(
              () => load(bytes),
              throwsA(
                isA<FormatException>()
                    .having((e) => e.message, 'message', contains(message)),
              ),
            );
          });
        }

        test('a blob cut anywhere', () {
          for (var length = 0; length < blob.length; length++) {
            expect(
              () => load(blob.sublist(0, length)),
              throwsFormatException,
              reason: '$length bytes',
            );
          }
        });
      });

      group('a peer that compacts agrees with the history after a concurrent',
          () {
        void check(
          String name, {
          required List<String> shared,
          required void Function(CRDTFugueMovableListHandler<String>) late,
          required void Function(CRDTFugueMovableListHandler<String>) compacted,
          required List<String> expected,
        }) {
          test(name, () {
            final a = CRDTDocument(documentId: 'doc', peerId: peerA);
            final b = CRDTDocument(documentId: 'doc', peerId: peerB);
            final listA = a.handler(spec, 'list')..insertAll(0, shared);
            final listB = b.handler(spec, 'list');
            b.importChanges(a.exportChanges());
            late(listA);
            compacted(listB);
            final fromA = a.exportChanges();
            final fromB = b.exportChanges();

            b.takeSnapshot();
            a.importChanges(fromB);
            b.importChanges(fromA);

            expect(listA.value, expected);
            expect(listB.value, expected);
            expect(
              b.takeSnapshot().data['list'],
              a.takeSnapshot().data['list'],
            );
          });
        }

        check(
          'insert at the same place',
          shared: ['a'],
          late: (list) => list.insert(0, 'A'),
          compacted: (list) => list.insert(0, 'B'),
          expected: ['A', 'B', 'a'],
        );
        check(
          'insert next to an element it deleted',
          shared: ['a', 'b'],
          late: (list) => list.insert(2, 'A'),
          compacted: (list) => list
            ..delete(1)
            ..insert(1, 'B'),
          expected: ['a', 'A', 'B'],
        );
        check(
          'insert next to a slot a move left',
          shared: ['a', 'b', 'c'],
          late: (list) => list.insert(3, 'A'),
          compacted: (list) => list.move(2, 0),
          expected: ['c', 'a', 'b', 'A'],
        );
        check(
          'move to the same place',
          shared: ['a', 'b', 'c'],
          late: (list) => list.move(2, 0),
          compacted: (list) => list.move(1, 0),
          expected: ['c', 'b', 'a'],
        );
        check(
          'update and move of an element it deleted',
          shared: ['a', 'b', 'c'],
          late: (list) => list
            ..update(1, 'B')
            ..move(1, 0),
          compacted: (list) => list.delete(1),
          expected: ['a', 'c'],
        );
      });
    });
  });
}
