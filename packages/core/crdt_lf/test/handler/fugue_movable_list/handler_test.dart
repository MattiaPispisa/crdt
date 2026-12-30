// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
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
  });
}
