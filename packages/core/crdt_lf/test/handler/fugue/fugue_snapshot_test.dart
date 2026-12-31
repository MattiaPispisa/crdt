// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf/src/algorithm/fugue/tree.dart';
import 'package:crdt_lf/src/handler/fugue/element_id_floor.dart';
import 'package:crdt_lf/src/handler/fugue/fugue_snapshot.dart';
import 'package:hlc_dart/hlc_dart.dart';
import 'package:test/test.dart';

/// One ASCII byte per value, so the framing is what the assertions see.
Uint8List _encodeRun(List<String> values) =>
    Uint8List.fromList(values.join().codeUnits);

List<String> _decodeRun(Uint8List blob, int length) =>
    String.fromCharCodes(blob).split('');

OperationId _stamp(PeerId peer, int l) =>
    OperationId(peer, HybridLogicalClock(l: l, c: 0));

/// Appends [values] to [tree], each one after the last.
void _append(FugueTree<String> tree, PeerId peer, int from, String values) {
  var counter = from;
  for (final value in values.split('')) {
    tree.insert(
      newID: FugueElementID(peer, counter),
      value: value,
      leftOrigin: counter == from
          ? tree.nodes().isEmpty
              ? FugueElementID.nullID()
              : tree.nodes().last.id
          : FugueElementID(peer, counter - 1),
      rightOrigin: FugueElementID.nullID(),
    );
    counter += 1;
  }
}

void main() {
  final peerA = PeerId.parse('00000000-0000-4000-8000-00000000000a');
  final peerB = PeerId.parse('00000000-0000-4000-8000-00000000000b');
  final peerC = PeerId.parse('00000000-0000-4000-8000-00000000000d');
  // Sorts between B and C.
  final between = PeerId.parse('00000000-0000-4000-8000-00000000000c');

  Uint8List write(FugueTree<String> tree, Map<PeerId, int> floor) =>
      FugueSnapshot.write<String>(
        tree: tree,
        floor: floor,
        encodeRun: _encodeRun,
      );

  FugueSnapshotData<String> read(Uint8List bytes) =>
      FugueSnapshot.read<String>(bytes, decodeRun: _decodeRun);

  FugueTree<String> restore(FugueSnapshotData<String> data) =>
      FugueTree<String>.empty()
        ..bulkSeed(
          data.nodes,
          data.stamps,
          live: data.live,
          placements: data.placements,
        );

  // The links and the positional index must both be back.
  void expectSameTree(FugueTree<String> actual, FugueTree<String> expected) {
    expect(actual.structuralSequence(), expected.structuralSequence());
    final indexed = <({FugueElementID id, bool deleted})>[];
    actual.forEachNode((id, value, {required deleted}) {
      indexed.add((id: id, deleted: deleted));
    });
    expect(indexed, expected.structuralSequence());
    expect(actual.values(), expected.values());
  }

  group('FugueSnapshot', () {
    test('read ignores the bytes after the element id floor', () {
      final tree = FugueTree<String>.empty();
      _append(tree, peerA, 0, 'abc');
      tree.delete(FugueElementID(peerA, 1));
      final bytes = write(tree, {peerA: 2});
      final extended = Uint8List.fromList([...bytes, 9, 8, 7, 0, 0, 0, 3]);

      final plain = read(bytes);
      final data = read(extended);

      expect(data.nodes.map((n) => n.id), plain.nodes.map((n) => n.id));
      expect(data.nodes.map((n) => n.value), plain.nodes.map((n) => n.value));
      expect(data.live, plain.live);
      expect(data.floor, plain.floor);
    });

    test('round-trips nodes, stamps and floor through a restored tree', () {
      final tree = FugueTree<String>.empty();
      _append(tree, peerA, 0, 'abc');
      _append(tree, peerB, 0, 'de');
      _append(tree, peerA, 3, 'f');
      tree
        ..delete(FugueElementID(peerA, 1))
        ..update(
          nodeID: FugueElementID(peerB, 1),
          value: 'E',
          stamp: _stamp(peerB, 7),
        );

      final floor = {peerA: 3, peerB: 1};
      final data = read(write(tree, floor));

      final restored = FugueTree<String>.empty()
        ..bulkSeed(data.nodes, data.stamps, live: data.live);

      expect(restored.values(), equals(tree.values()));
      expect(
        restored.nodes().map((n) => n.id).toList(),
        equals(tree.nodes().map((n) => n.id).toList()),
      );
      for (var i = 0; i < tree.nodes().length; i++) {
        expect(restored.findNodeAtPosition(i), equals(tree.nodes()[i].id));
      }
      expect(restored.stamps, equals(tree.stamps));
      expect(data.floor, equals(floor));
    });

    // Without the stamps a snapshot would let an update this document had
    // already rejected win on reload: a lost update nobody sees.
    test('a restored tree still refuses an update older than the one it kept',
        () {
      final tree = FugueTree<String>.empty();
      _append(tree, peerA, 0, 'ab');
      tree.update(
        nodeID: FugueElementID(peerA, 0),
        value: 'A',
        stamp: _stamp(peerA, 20),
      );

      final data = read(write(tree, {peerA: 1}));
      final restored = FugueTree<String>.empty()
        ..bulkSeed(data.nodes, data.stamps);

      expect(
        restored.update(
          nodeID: FugueElementID(peerA, 0),
          value: 'stale',
          stamp: _stamp(peerA, 10),
        ),
        isFalse,
      );
      expect(restored.values(), equals(['A', 'b']));
    });

    // The point of the run framing: one peer typing into a document spends a
    // handful of bytes on ids instead of one id per element.
    test('a single peer writing in order collapses into one run', () {
      final tree = FugueTree<String>.empty();
      _append(tree, peerA, 0, 'a' * 500);

      final bytes = write(tree, {peerA: 499});
      final runCount = UVarint.read(bytes, offset: 1).value;

      expect(runCount, equals(1));
      expect(read(bytes).nodes, hasLength(500));
      // 500 values, one id, one liveness bitmap, one floor entry: nowhere
      // near an id per element.
      expect(bytes.length, lessThan(700));
    });

    test('a gap in the counters opens a new run', () {
      final tree = FugueTree<String>.empty();
      _append(tree, peerA, 0, 'ab');
      _append(tree, peerA, 5, 'c');

      final bytes = write(tree, {peerA: 5});
      expect(UVarint.read(bytes, offset: 1).value, equals(2));
      expect(
        read(bytes).nodes.map((n) => n.value).toList(),
        equals(['a', 'b', 'c']),
      );
    });

    // A deletion used to cut the run in two and drop the element. Keeping the
    // tombstone inside the run is what lets the element come back whole, and
    // it costs one bit instead of a second id.
    test('a deletion in the middle of a run keeps the run whole', () {
      final tree = FugueTree<String>.empty();
      _append(tree, peerA, 0, 'abc');
      tree.delete(FugueElementID(peerA, 1));

      final bytes = write(tree, {peerA: 2});
      expect(UVarint.read(bytes, offset: 1).value, equals(1));

      final data = read(bytes);
      expect(data.nodes.map((n) => n.value).toList(), equals(['a', 'b', 'c']));
      expect(data.live, equals([true, false, true]));

      final restored = FugueTree<String>.empty()
        ..bulkSeed(data.nodes, data.stamps, live: data.live);
      expect(restored.values(), equals(['a', 'c']));
    });

    // Builds up to 4.0.0 put one stamp per tombstone in this table. Nothing
    // ever read them, so the writer stopped, but the table stayed in the
    // layout — and everything after it is only reachable by stepping over it.
    test('the reader steps over a liveness table an older build wrote', () {
      final out = BytesBuilder(copy: false)..addByte(1);
      UVarint.write(1, out); // one run
      out
        ..add(FugueElementID(peerA, 0).toBytes())
        ..addByte(2) // length, as a uvarint
        ..addByte(0x01); // liveness bits: element 0 live, element 1 gone
      final blob = _encodeRun(['a', 'b']);
      UVarint.write(blob.length, out);
      out.add(blob);

      UVarint.write(0, out); // no update stamps
      UVarint.write(1, out); // one liveness stamp, from the older build
      out
        ..add(FugueElementID(peerA, 1).toBytes())
        ..add(_stamp(peerA, 9).toUint8List());
      ElementIdFloor.write({peerA: 1}, out);

      final data = read(out.toBytes());

      expect(data.nodes.map((n) => n.value).toList(), equals(['a', 'b']));
      expect(data.live, equals([true, false]));
      // The reader landed on the floor, so it stepped over exactly the right
      // number of bytes.
      expect(data.floor, equals({peerA: 1}));

      final restored = FugueTree<String>.empty()
        ..bulkSeed(data.nodes, data.stamps, live: data.live);
      expect(restored.values(), equals(['a']));
    });

    test('a reloaded tree has the same links', () {
      final tree = FugueTree<String>.empty();
      _append(tree, peerA, 0, 'a' * (FugueTree.maxRunLength + 100));
      void insert(PeerId peer, int counter, int? left, int? right) =>
          tree.insert(
            newID: FugueElementID(peer, counter),
            value: 'b',
            leftOrigin: left == null
                ? FugueElementID.nullID()
                : FugueElementID(peerA, left),
            rightOrigin: right == null
                ? FugueElementID.nullID()
                : FugueElementID(peerA, right),
          );
      // Left children of the first element and of two inner ones.
      insert(peerB, 0, null, 0);
      insert(peerC, 0, null, 0);
      insert(peerB, 1, 9, 10);
      insert(peerC, 1, 9, 10);
      insert(peerB, 2, 149, 150);
      // Right siblings of the next element of the run, and of each other.
      insert(peerB, 3, 40, null);
      insert(peerC, 2, 40, null);
      insert(peerB, 4, FugueTree.maxRunLength - 1, null);
      // Both sides of the root.
      insert(peerC, 3, 999, null);
      insert(peerC, 4, null, null);
      for (final counter in [0, 10, 40, 150]) {
        tree.delete(FugueElementID(peerA, counter));
      }
      tree.delete(FugueElementID(peerC, 1));

      final bytes = write(tree, {});
      final restored = restore(read(bytes));

      expectSameTree(restored, tree);
      expect(write(restored, {}), bytes);
      // Concurrent inserts land between the siblings already there.
      var counter = 0;
      for (final (left, right) in [
        (null, 0),
        (9, 10),
        (149, 150),
        (40, null),
        (40, 41),
        (FugueTree.maxRunLength - 1, FugueTree.maxRunLength),
      ]) {
        for (final target in [tree, restored]) {
          target.insert(
            newID: FugueElementID(between, counter),
            value: 'z',
            leftOrigin: left == null
                ? FugueElementID.nullID()
                : FugueElementID(peerA, left),
            rightOrigin: right == null
                ? FugueElementID.nullID()
                : FugueElementID(peerA, right),
          );
        }
        counter += 1;
      }
      expectSameTree(restored, tree);
    });

    test('adjacent ids that are no chain keep their links', () {
      final c0 = FugueElementID(peerA, 0);
      final c1 = FugueElementID(peerA, 1);
      final n = FugueElementID(peerB, 0);
      final tree = FugueTree<String>.empty()
        ..insert(
          newID: c0,
          value: '0',
          leftOrigin: FugueElementID.nullID(),
          rightOrigin: FugueElementID.nullID(),
        )
        ..insert(
          newID: n,
          value: 'N',
          leftOrigin: c0,
          rightOrigin: FugueElementID.nullID(),
        )
        ..insert(newID: c1, value: '1', leftOrigin: c0, rightOrigin: n);
      final restored = restore(read(write(tree, {})));

      final first = PeerId.parse('00000000-0000-4000-8000-000000000001');
      for (final target in [tree, restored]) {
        target.insert(
          newID: FugueElementID(first, 0),
          value: 'x',
          leftOrigin: c0,
          rightOrigin: n,
        );
      }

      expect(tree.values(), ['0', 'x', '1', 'N']);
      expectSameTree(restored, tree);
    });

    // `mergeSnapshot` takes two concurrent blobs of a handler only when their
    // bytes are equal.
    test('equal states give equal bytes, whatever order they arrived in', () {
      const length = FugueTree.maxRunLength + 72;
      void type(FugueTree<String> tree, int from, int to) {
        for (var i = from; i < to; i++) {
          tree.insert(
            newID: FugueElementID(peerA, i),
            value: 'a',
            leftOrigin:
                i == 0 ? FugueElementID.nullID() : FugueElementID(peerA, i - 1),
            rightOrigin: FugueElementID.nullID(),
          );
        }
      }

      void branch(FugueTree<String> tree, PeerId peer) => tree.insert(
            newID: FugueElementID(peer, 0),
            value: 'b',
            leftOrigin: FugueElementID(peerA, 63),
            rightOrigin: FugueElementID.nullID(),
          );
      void update(FugueTree<String> tree, PeerId peer) => tree.update(
            nodeID: FugueElementID(peer, 0),
            value: 'u',
            stamp: _stamp(peer, 9),
          );

      final first = FugueTree<String>.empty();
      type(first, 0, length);
      for (final peer in [peerB, peerC]) {
        branch(first, peer);
        update(first, peer);
      }
      update(first, peerA);

      var second = FugueTree<String>.empty();
      type(second, 0, 64);
      update(second, peerA);
      branch(second, peerC);
      update(second, peerC);
      second = restore(read(write(second, {})));
      type(second, 64, length);
      branch(second, peerB);
      update(second, peerB);

      expect(
        write(second, {peerC: 0, peerA: length - 1, peerB: 0}),
        write(first, {peerA: length - 1, peerB: 0, peerC: 0}),
      );
    });

    test('an empty tree round-trips', () {
      final data = read(write(FugueTree<String>.empty(), {}));
      expect(data.nodes, isEmpty);
      expect(data.stamps, isEmpty);
      expect(data.live, isEmpty);
      expect(data.floor, isEmpty);
    });

    group('refuses', () {
      late Uint8List valid;

      setUp(() {
        final tree = FugueTree<String>.empty();
        _append(tree, peerA, 0, 'abc');
        valid = write(tree, {peerA: 2});
      });

      test('an empty buffer', () {
        expect(() => read(Uint8List(0)), throwsFormatException);
      });

      test('a version this build does not write', () {
        for (final version in [0, 3, 255]) {
          final other = Uint8List.fromList(valid)..[0] = version;
          expect(
            () => read(other),
            throwsA(
              isA<FormatException>().having(
                (e) => e.message,
                'message',
                // Reworded when the reader moved to a min..max range: the
                // message now says which side of it the blob falls on.
                allOf(
                  contains('Fugue snapshot version $version'),
                  contains('this build reads'),
                ),
              ),
            ),
          );
        }
      });

      test('a placement that contradicts the sequence', () {
        // version, run count, id of 18 bytes, length: then the placement.
        // 3 makes the first element the left child of itself.
        final broken = Uint8List.fromList(valid)..[21] = 3;
        expect(() => read(broken), throwsFormatException);
      });

      test('a run that starts at the root', () {
        final broken = Uint8List.fromList([2, 1, 0, 1, 0, 1, 1, 97, 0, 0, 0]);
        expect(() => read(broken), throwsFormatException);
      });

      test('a buffer that stops before the floor', () {
        expect(
          () => read(Uint8List.sublistView(valid, 0, valid.length - 1)),
          throwsFormatException,
        );
      });

      test('a run whose blob holds fewer values than it declares', () {
        // The run of three declares three, the decoder finds two.
        expect(
          () => FugueSnapshot.read<String>(
            valid,
            decodeRun: (blob, length) => _decodeRun(blob, length)..removeLast(),
          ),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('declares 3 elements but decodes to 2'),
            ),
          ),
        );
      });
    });
  });
}
