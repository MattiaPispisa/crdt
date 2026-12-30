// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:test/test.dart';

import '../../helpers/frozen_value.dart';
import '../conformance/handler_conformance.dart';

void main() {
  runHandlerConformanceTests(
    spec: CRDTFugueListHandler.spec<String>('CRDTFugueListHandler<String>'),
    read: (list) => List.of(list.value),
    edit: (list, random, token) {
      final length = list.length;
      switch (length == 0 ? 0 : random.nextInt(3)) {
        case 0:
          list.insert(random.nextInt(length + 1), token);
        case 1:
          list.delete(random.nextInt(length), random.nextInt(3) + 1);
        case _:
          list.update(random.nextInt(length), token);
      }
    },
  );

  group('CRDTFugueListHandler', () {
    test('operations expose their fields via toPayload', () {
      final peer = PeerId.parse('37f1ec87-6ea5-430b-a627-a6b92b56a02d');
      final doc = CRDTDocument(peerId: peer);
      final list = CRDTFugueListHandler<int>(doc, 'list', handlerType: 'ints')
        ..insertAll(0, [1, 2])
        ..update(0, 3)
        ..delete(1, 1);
      final payloads = [for (final op in list.operations()) op.toPayload()];
      final first = FugueElementID(peer, 0).toString();
      final second = FugueElementID(peer, 1).toString();

      expect(payloads[0], containsPair('leftOrigin', 'null'));
      expect(payloads[0], containsPair('rightOrigin', 'null'));
      expect(payloads[0]['items'], [
        {'id': first, 'value': 1},
        {'id': second, 'value': 2},
      ]);
      expect(payloads[1]['items'], [
        {'id': first, 'value': 3},
      ]);
      expect(payloads[2]['items'], [second]);
    });

    test('value is frozen until the next change', () {
      final doc = CRDTDocument();
      final list =
          CRDTFugueListHandler<int>(doc, 'frozen', handlerType: 'frozen')
            ..insert(0, 1);

      expectFrozenValue<List<int>>(
        read: () => list.value,
        edit: (value) => value.add(2),
        write: () => list.insert(0, 3),
      );
    });

    test('should handle basic operations', () {
      final doc = CRDTDocument(
        peerId: PeerId.parse('37f1ec87-6ea5-430b-a627-a6b92b56a02d'),
      );
      final handler = CRDTFugueListHandler<String>(
        doc,
        'list1',
        handlerType: 'CRDTFugueListHandler<String>',
      )
        ..insert(0, 'Hello')
        ..insert(1, 'World')
        ..insert(2, '!');

      expect(handler.value, ['Hello', 'World', '!']);
      expect(handler.length, 3);
      expect(handler[0], 'Hello');

      // Insert in the middle
      handler.insert(1, 'Brave');
      expect(handler.value, ['Hello', 'Brave', 'World', '!']);

      // Delete elements
      handler.delete(1, 1); // Delete 'Brave'
      expect(handler.value, ['Hello', 'World', '!']);

      // Delete out of bounds is a no-op
      handler.delete(5, 1);
      expect(handler.value, ['Hello', 'World', '!']);

      // Update an element
      handler.update(0, 'Hello,');
      expect(handler.value, ['Hello,', 'World', '!']);

      // Update out of bounds is a no-op
      handler.update(9, 'nope');
      expect(handler.value, ['Hello,', 'World', '!']);
    });

    test('should work with non-string values', () {
      final doc = CRDTDocument();
      final handler = CRDTFugueListHandler<int>(
        doc,
        'ints',
        handlerType: 'CRDTFugueListHandler<int>',
      )
        ..insert(0, 1)
        ..insert(1, 2)
        ..insert(2, 3);

      expect(handler.value, [1, 2, 3]);

      handler.update(1, 20);
      expect(handler.value, [1, 20, 3]);
    });

    test('should converge on concurrent insertions in the same region', () {
      final doc1 = CRDTDocument(
        peerId: PeerId.parse('45ee6b65-b393-40b7-9755-8b66dc7d0518'),
      );
      final handler1 = CRDTFugueListHandler<String>(
        doc1,
        'list1',
        handlerType: 'CRDTFugueListHandler<String>',
      );

      final doc2 = CRDTDocument(
        peerId: PeerId.parse('a90dfced-cbf0-4a49-9c64-f5b7b62fdc18'),
      );
      final handler2 = CRDTFugueListHandler<String>(
        doc2,
        'list1',
        handlerType: 'CRDTFugueListHandler<String>',
      );

      handler1.insert(0, 'Hello');
      doc2.importChanges(doc1.exportChanges());
      expect(handler2.value, ['Hello']);

      // Concurrent edits at the same position
      handler1.insert(1, 'World');
      handler2.insert(1, 'Dart');

      final changes1 = doc1.exportChanges();
      final changes2 = doc2.exportChanges();
      doc2.importChanges(changes1);
      doc1.importChanges(changes2);

      // Both peers converge to the same order
      expect(handler1.value, handler2.value);
      expect(handler1.value.length, 3);
      expect(handler1.value.contains('World'), isTrue);
      expect(handler1.value.contains('Dart'), isTrue);
    });

    test('should not interleave concurrent runs (Fugue property)', () {
      final doc1 = CRDTDocument(
        peerId: PeerId.parse('45ee6b65-b393-40b7-9755-8b66dc7d0518'),
      );
      final h1 = CRDTFugueListHandler<String>(
        doc1,
        'list1',
        handlerType: 'CRDTFugueListHandler<String>',
      );

      final doc2 = CRDTDocument(
        peerId: PeerId.parse('a90dfced-cbf0-4a49-9c64-f5b7b62fdc18'),
      );
      final h2 = CRDTFugueListHandler<String>(
        doc2,
        'list1',
        handlerType: 'CRDTFugueListHandler<String>',
      );

      // Both peers insert a run of three elements at the front concurrently
      h1
        ..insert(0, 'a1')
        ..insert(1, 'a2')
        ..insert(2, 'a3');
      h2
        ..insert(0, 'b1')
        ..insert(1, 'b2')
        ..insert(2, 'b3');

      final c1 = doc1.exportChanges();
      final c2 = doc2.exportChanges();
      doc2.importChanges(c1);
      doc1.importChanges(c2);

      expect(h1.value, h2.value);

      // Each peer's run must stay contiguous: no b* between two a*.
      final result = h1.value;
      final aStart = result.indexOf('a1');
      expect(result.sublist(aStart, aStart + 3), ['a1', 'a2', 'a3']);
      final bStart = result.indexOf('b1');
      expect(result.sublist(bStart, bStart + 3), ['b1', 'b2', 'b3']);
    });

    test('insertAll inserts a contiguous run atomically', () {
      final doc = CRDTDocument();
      final handler = CRDTFugueListHandler<String>(
        doc,
        'list1',
        handlerType: 'CRDTFugueListHandler<String>',
      )
        ..insert(0, 'a')
        ..insert(1, 'd')
        ..insertAll(1, ['b', 'c']);

      expect(handler.value, ['a', 'b', 'c', 'd']);

      // Empty insertAll is a no-op
      handler.insertAll(0, const []);
      expect(handler.value, ['a', 'b', 'c', 'd']);
    });

    test('concurrent insertAll runs stay contiguous and converge', () {
      final doc1 = CRDTDocument(
        peerId: PeerId.parse('45ee6b65-b393-40b7-9755-8b66dc7d0518'),
      );
      final h1 = CRDTFugueListHandler<String>(
        doc1,
        'list1',
        handlerType: 'CRDTFugueListHandler<String>',
      );

      final doc2 = CRDTDocument(
        peerId: PeerId.parse('a90dfced-cbf0-4a49-9c64-f5b7b62fdc18'),
      );
      final h2 = CRDTFugueListHandler<String>(
        doc2,
        'list1',
        handlerType: 'CRDTFugueListHandler<String>',
      );

      // Both peers insert a run of three elements at the front concurrently
      h1.insertAll(0, ['a1', 'a2', 'a3']);
      h2.insertAll(0, ['b1', 'b2', 'b3']);

      final c1 = doc1.exportChanges();
      final c2 = doc2.exportChanges();
      doc2.importChanges(c1);
      doc1.importChanges(c2);

      expect(h1.value, h2.value);
      final result = h1.value;
      final aStart = result.indexOf('a1');
      expect(result.sublist(aStart, aStart + 3), ['a1', 'a2', 'a3']);
      final bStart = result.indexOf('b1');
      expect(result.sublist(bStart, bStart + 3), ['b1', 'b2', 'b3']);
    });

    // The list has its own operation class and its own value codec, so the
    // update path is different code from the text one even though the rule
    // it follows is the same.
    test('two peers updating the same element converge on one value', () {
      final doc1 = CRDTDocument(
        peerId: PeerId.parse('45ee6b65-b393-40b7-9755-8b66dc7d0518'),
      );
      final h1 = CRDTFugueListHandler<String>(
        doc1,
        'list1',
        handlerType: 'CRDTFugueListHandler<String>',
      )
        ..insert(0, 'a')
        ..insert(1, 'b');

      final doc2 = CRDTDocument(
        peerId: PeerId.parse('a90dfced-cbf0-4a49-9c64-f5b7b62fdc18'),
      );
      final h2 = CRDTFugueListHandler<String>(
        doc2,
        'list1',
        handlerType: 'CRDTFugueListHandler<String>',
      );
      doc2.importChanges(doc1.exportChanges());

      h1.update(0, 'from 1');
      h2.update(0, 'from 2');

      doc1.importChanges(doc2.exportChanges());
      doc2.importChanges(doc1.exportChanges());

      expect(h1.value, equals(h2.value));
      expect(h1.value.first, anyOf('from 1', 'from 2'));
      expect(h1.length, equals(2));
    });

    test('a peer that compacts before a concurrent insert reads the same order',
        () {
      final spec = CRDTFugueListHandler.spec<String>('list');
      final a = CRDTDocument(
        documentId: 'doc',
        peerId: PeerId.parse('00000000-0000-4000-8000-000000000001'),
      );
      final b = CRDTDocument(
        documentId: 'doc',
        peerId: PeerId.parse('00000000-0000-4000-8000-000000000002'),
      );
      final listA = a.handler(spec, 'list');
      final listB = b.handler(spec, 'list');
      listA.insert(0, 'A');
      b.importChanges(a.exportChanges());
      listA.insert(0, 'B');
      listB.insert(0, 'C');
      final fromA = a.exportChanges();
      final fromB = b.exportChanges();

      b.takeSnapshot();
      a.importChanges(fromB);
      b.importChanges(fromA);

      expect(listA.value, ['B', 'C', 'A']);
      expect(listB.value, ['B', 'C', 'A']);
    });

    test('toString includes id and value', () {
      final doc = CRDTDocument();
      final handler = CRDTFugueListHandler<String>(
        doc,
        'list1',
        handlerType: 'CRDTFugueListHandler<String>',
      )..insert(0, 'a');
      expect(handler.toString(), contains('list1'));
      expect(handler.toString(), contains('a'));
    });
  });
}
