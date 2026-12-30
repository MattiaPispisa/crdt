// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf/src/algorithm/fugue/run.dart';
import 'package:crdt_lf/src/algorithm/fugue/tree.dart';
import 'package:crdt_lf/src/utils/binary_search.dart';

/// A run of a Fugue snapshot blob: `length` elements with consecutive ids from
/// `startID`, and the `placement` of the first one, as `FugueSnapshot` lays it
/// out.
typedef FuguePlacedRun = ({
  FugueElementID startID,
  int length,
  int placement,
});

/// Turns the links of a Fugue tree into the placements of a blob, and back.
abstract final class FuguePlacements {
  /// The runs of [tree], tombstones included, in sequence order.
  ///
  /// Two trees with the same elements and links give the same runs.
  static List<FuguePlacedRun> runsOf(FugueTree<Object?> tree) {
    final starts = <FugueElementID>[];
    final lengths = <int>[];
    final links = <({FugueElementID parentID, FugueSide side})?>[];

    var previousID = FugueElementID.nullID();
    tree.forEachRun((startID, length, parentID, side) {
      final follows = side == FugueSide.right && parentID == previousID;
      if (follows &&
          starts.isNotEmpty &&
          startID.replicaID == starts.last.replicaID &&
          startID.counter == starts.last.counter! + lengths.last) {
        lengths.last += length;
      } else {
        starts.add(startID);
        lengths.add(length);
        links.add(follows ? null : (parentID: parentID, side: side));
      }
      previousID = FugueElementID(
        startID.replicaID,
        startID.counter! + length - 1,
      );
    });

    final sequence = _Sequence(starts, lengths);
    return [
      for (var i = 0; i < starts.length; i++)
        (
          startID: starts[i],
          length: lengths[i],
          placement: switch (links[i]) {
            null => 0,
            (:final parentID, :final side) => 1 +
                2 * (parentID.isNull ? 0 : 1 + sequence.indexOf(parentID)) +
                (side == FugueSide.left ? 0 : 1),
          },
        ),
    ];
  }

  /// The placements [runs] hold, in sequence order, without the elements whose
  /// `placement` is `0`.
  ///
  /// Throws a [FormatException] when [runs] do not describe a tree that reads
  /// as the sequence they list.
  static List<FuguePlacement> decode(List<FuguePlacedRun> runs) {
    for (final run in runs) {
      if (run.startID.isNull || run.length < 1) {
        throw const FormatException('Fugue run without elements');
      }
    }
    final sequence = _Sequence(
      [for (final run in runs) run.startID],
      [for (final run in runs) run.length],
    )..checkUnique();

    final placements = <FuguePlacement>[];
    for (var i = 0; i < runs.length; i++) {
      final placement = runs[i].placement;
      if (placement == 0) {
        continue;
      }
      if (placement < 0 || placement > 2 * sequence.length + 2) {
        throw const FormatException('Fugue parent outside the sequence');
      }
      final index = sequence.offsets[i];
      final parent = (placement - 1) ~/ 2 - 1;
      if (parent == index) {
        throw const FormatException('Fugue element placed under itself');
      }
      placements.add(
        (
          index: index,
          parent: parent,
          side: placement.isOdd ? FugueSide.left : FugueSide.right,
        ),
      );
    }
    _checkOrder(sequence, placements);
    return placements;
  }

  static void _checkOrder(
    _Sequence sequence,
    List<FuguePlacement> placements,
  ) {
    if (placements.isEmpty) {
      return;
    }

    final starts = {
      0,
      for (final placement in placements) ...[
        placement.index,
        placement.cut,
      ],
    }.where((start) => start >= 0 && start < sequence.length).toList()
      ..sort();
    final nodeAt = {
      for (var p = 0; p < starts.length; p++) starts[p]: p + 1,
      sequence.length: starts.length + 1,
    };
    final left = List<List<int>?>.filled(starts.length + 1, null);
    final right = List<List<int>?>.filled(starts.length + 1, null);

    final ids = <FugueElementID>[];
    var run = 0;
    var next = 0;
    for (var p = 0; p < starts.length; p++) {
      final start = starts[p];
      while (run + 1 < sequence.offsets.length &&
          sequence.offsets[run + 1] <= start) {
        run++;
      }
      ids.add(sequence.idIn(run, start));

      var parent = p;
      var children = right;
      if (next < placements.length && placements[next].index == start) {
        final placement = placements[next++];
        if (placement.side == FugueSide.left) {
          children = left;
          parent = placement.parent < 0 ? 0 : nodeAt[placement.parent]!;
        } else {
          parent = placement.parent < 0 ? 0 : nodeAt[placement.cut]! - 1;
        }
      }
      final siblings = children[parent] ??= <int>[];
      if (siblings.isNotEmpty &&
          ids[siblings.last - 1].compareTo(ids[p]) >= 0) {
        throw const FormatException('Fugue siblings out of order');
      }
      siblings.add(p + 1);
    }

    // The links come from another peer: read in order, they must give back the
    // sequence. A stack, because a deep tree overflows recursion.
    final stack = <int>[...?right[0]?.reversed, ...?left[0]?.reversed];
    var visited = 0;
    while (stack.isNotEmpty) {
      final node = stack.removeLast();
      if (node < 0) {
        visited++;
        if (visited != -node) {
          throw const FormatException('Fugue links contradict the sequence');
        }
        continue;
      }
      stack
        ..addAll(right[node]?.reversed ?? const [])
        ..add(-node)
        ..addAll(left[node]?.reversed ?? const []);
    }
    if (visited != starts.length) {
      throw const FormatException('Fugue links leave elements out');
    }
  }
}

class _Sequence {
  _Sequence(this._starts, this._lengths) {
    for (var i = 0; i < _starts.length; i++) {
      offsets.add(length);
      length += _lengths[i];
      (_runsByPeer[_starts[i].replicaID] ??= <int>[]).add(i);
    }
    for (final runs in _runsByPeer.values) {
      runs.sort((a, b) => _starts[a].counter!.compareTo(_starts[b].counter!));
    }
  }

  final List<FugueElementID> _starts;
  final List<int> _lengths;

  final Map<PeerId, List<int>> _runsByPeer = {};

  final List<int> offsets = [];

  int length = 0;

  FugueElementID idIn(int run, int index) => FugueElementID(
        _starts[run].replicaID,
        _starts[run].counter! + index - offsets[run],
      );

  int indexOf(FugueElementID id) {
    final runs = _runsByPeer[id.replicaID]!;
    final counter = id.counter!;
    final after = runs.lowerBoundBy<int>(
      counter,
      (run, c) => _starts[run].counter! <= c ? -1 : 1,
    );
    final run = runs[after - 1];
    return offsets[run] + counter - _starts[run].counter!;
  }

  void checkUnique() {
    for (final runs in _runsByPeer.values) {
      for (var i = 1; i < runs.length; i++) {
        final before = runs[i - 1];
        if (_starts[runs[i]].counter! <
            _starts[before].counter! + _lengths[before]) {
          throw const FormatException('Fugue element id repeated');
        }
      }
    }
  }
}
