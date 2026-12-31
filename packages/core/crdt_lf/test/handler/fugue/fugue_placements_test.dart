// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf/src/algorithm/fugue/run.dart';
import 'package:crdt_lf/src/algorithm/fugue/tree.dart';
import 'package:crdt_lf/src/handler/fugue/fugue_placements.dart';
import 'package:test/test.dart';

void main() {
  final peerA = PeerId.parse('00000000-0000-4000-8000-00000000000a');
  final peerB = PeerId.parse('00000000-0000-4000-8000-00000000000b');
  final root = FugueElementID.nullID();

  FuguePlacedRun run(PeerId peer, int counter, int length, int placement) => (
        startID: FugueElementID(peer, counter),
        length: length,
        placement: placement,
      );

  group('FuguePlacements', () {
    test('names every parent by its place in the sequence', () {
      final a0 = FugueElementID(peerA, 0);
      final a1 = FugueElementID(peerA, 1);
      final tree = FugueTree<String>.empty()
        ..insert(newID: a0, value: '', leftOrigin: root, rightOrigin: root)
        ..insert(newID: a1, value: '', leftOrigin: a0, rightOrigin: root)
        ..insert(
          newID: FugueElementID(peerA, 2),
          value: '',
          leftOrigin: a1,
          rightOrigin: root,
        )
        // A left child of a1, a right child of a0 and of the root, and a left
        // child of the root: no origin of it is known.
        ..insert(
          newID: FugueElementID(peerB, 0),
          value: '',
          leftOrigin: a0,
          rightOrigin: a1,
        )
        ..insert(
          newID: FugueElementID(peerB, 5),
          value: '',
          leftOrigin: a0,
          rightOrigin: root,
        )
        ..insert(
          newID: FugueElementID(peerB, 7),
          value: '',
          leftOrigin: root,
          rightOrigin: root,
        )
        ..insert(
          newID: FugueElementID(peerB, 9),
          value: '',
          leftOrigin: FugueElementID(peerB, 100),
          rightOrigin: root,
        );

      final runs = FuguePlacements.runsOf(tree);

      expect(runs, [
        run(peerB, 9, 1, 1), // the root, left
        run(peerA, 0, 1, 2), // the root, right
        run(peerB, 0, 1, 9), // element 3 (a1), left
        run(peerA, 1, 2, 6), // element 1 (a0), right
        run(peerB, 5, 1, 6), // element 1 (a0), right
        run(peerB, 7, 1, 2), // the root, right
      ]);
      expect(FuguePlacements.decode(runs), [
        (index: 0, parent: -1, side: FugueSide.left),
        (index: 1, parent: -1, side: FugueSide.right),
        (index: 2, parent: 3, side: FugueSide.left),
        (index: 3, parent: 1, side: FugueSide.right),
        (index: 5, parent: 1, side: FugueSide.right),
        (index: 6, parent: -1, side: FugueSide.right),
      ]);
    });

    test('a parent inside a run is not a cut in the blob', () {
      // B:0 is the right sibling of A:1, both under A:0.
      expect(
        FuguePlacements.decode([run(peerA, 0, 3, 0), run(peerB, 0, 1, 4)]),
        [(index: 3, parent: 0, side: FugueSide.right)],
      );
    });

    group('decode refuses', () {
      final cases = <String, List<FuguePlacedRun>>{
        'a parent past the end': [run(peerA, 0, 2, 7)],
        'an element that is its own parent': [run(peerA, 0, 2, 3)],
        'an id that repeats': [run(peerA, 0, 3, 0), run(peerA, 2, 1, 0)],
        'an empty run': [run(peerA, 0, 0, 0)],
        'a run that starts at the root': [
          (startID: root, length: 1, placement: 0),
        ],
        'siblings out of id order': [run(peerB, 0, 1, 0), run(peerA, 0, 1, 2)],
        'a sibling before the next element of the run': [
          run(peerB, 0, 2, 0),
          run(peerA, 0, 1, 4),
        ],
        'a left child after its parent': [
          run(peerA, 0, 1, 0),
          run(peerB, 0, 1, 3),
        ],
        'a right child before its parent': [
          run(peerA, 0, 1, 6),
          run(peerB, 0, 1, 2),
        ],
        'a right child outside the subtree of its parent': [
          run(peerA, 0, 1, 0),
          run(peerB, 0, 1, 2),
          run(peerB, 5, 1, 4),
        ],
        'a cycle': [run(peerA, 0, 1, 5), run(peerB, 0, 1, 4)],
        'a cycle next to a valid tree': [
          run(peerA, 0, 1, 0),
          run(peerB, 0, 1, 7),
          run(peerB, 5, 1, 6),
        ],
      };
      for (final MapEntry(key: name, value: runs) in cases.entries) {
        test(name, () {
          expect(() => FuguePlacements.decode(runs), throwsFormatException);
        });
      }
    });
  });
}
