// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:collection';

import 'package:crdt_lf/crdt_lf.dart';

/// The changes a document holds, and the causal graph between them.
///
/// A change enters only when every dependency is here, or is covered by the
/// version of the snapshot the history is replayed on.
class ChangeLog {
  /// Creates an empty log.
  ChangeLog()
      : _dag = DAG.empty(),
        _store = ChangeStore.empty();

  final DAG _dag;
  final ChangeStore _store;

  /// The ids of the changes no other change depends on.
  Set<OperationId> get frontiers => _dag.frontiers;

  /// The latest change of each peer in the log; the snapshot is not counted.
  VersionVector get versionVector => _dag.versionVector;

  /// How many changes the log holds.
  int get changeCount => _store.changeCount;

  /// Adds [change]; returns `false` when the log already holds it.
  ///
  /// A dependency missing from the log is accepted when [snapshotVersion] has
  /// seen it: a prune took it away. Throws [CausallyNotReadyException] for any
  /// other missing dependency, and then adds nothing.
  bool add(Change change, {VersionVector? snapshotVersion}) {
    if (_store.containsChangeKey(change.key)) {
      return false;
    }

    // The parents are read as packed keys and resolved through the store
    final parents = <OperationId>{};
    Set<OperationId>? missing;
    for (final key in change.depsKeys()) {
      final parent = _store.getChangeByKey(key);
      if (parent != null) {
        parents.add(parent.id);
      } else {
        (missing ??= <OperationId>{}).add(key.toOperationId());
      }
    }
    if (missing != null && !_coveredBy(missing, snapshotVersion)) {
      throw CausallyNotReadyException(
        'Change is not causally ready: ${change.id}',
      );
    }

    _store.addChange(change);
    _dag.addNode(change.id, parents);
    return true;
  }

  static bool _coveredBy(
    Set<OperationId> deps,
    VersionVector? snapshotVersion,
  ) {
    if (snapshotVersion == null) {
      return false;
    }
    for (final dep in deps) {
      if (!snapshotVersion.hasSeen(dep.peerId, dep.hlc)) {
        return false;
      }
    }
    return true;
  }

  /// [changes] in replay order (see [compareChangeOrder]), except that a
  /// change always comes after its dependencies among [changes].
  ///
  /// Throws [ChangesCycleException] when [changes] depend on each other in a
  /// cycle.
  static List<Change> sortTopologically(List<Change> changes) {
    final sorted = [...changes];
    if (!_isSorted(sorted)) {
      sorted.sort(_compareKeys);
    }
    for (final change in sorted) {
      for (final dep in change.depsKeys()) {
        if (dep.happenedAfterOrEqual(change.key)) {
          return _dependenciesFirst(sorted);
        }
      }
    }
    return sorted;
  }

  static int _compareKeys(Change a, Change b) => a.key.compareTo(b.key);

  static bool _isSorted(List<Change> changes) {
    for (var i = 1; i < changes.length; i++) {
      if (_compareKeys(changes[i - 1], changes[i]) > 0) {
        return false;
      }
    }
    return true;
  }

  static List<Change> _dependenciesFirst(List<Change> sorted) {
    final indexes = <OpIdKey, int>{
      for (var i = 0; i < sorted.length; i++) sorted[i].key: i,
    };
    final dependents = [for (final _ in sorted) <int>[]];
    final waitsFor = List.filled(sorted.length, 0);
    for (var i = 0; i < sorted.length; i++) {
      for (final dep in sorted[i].depsKeys()) {
        final index = indexes[dep];
        if (index != null) {
          dependents[index].add(i);
          waitsFor[i]++;
        }
      }
    }

    final ready = SplayTreeSet<int>.of([
      for (var i = 0; i < sorted.length; i++)
        if (waitsFor[i] == 0) i,
    ]);
    final result = <Change>[];
    while (ready.isNotEmpty) {
      final index = ready.first;
      ready.remove(index);
      result.add(sorted[index]);
      for (final dependent in dependents[index]) {
        if (--waitsFor[dependent] == 0) {
          ready.add(dependent);
        }
      }
    }

    if (result.length != sorted.length) {
      throw const ChangesCycleException('Cycle detected in changes');
    }
    return result;
  }

  /// Removes the changes [version] has seen.
  ///
  /// A change that stays loses its dependencies on the removed ones.
  /// [onPruned] gets the removed changes and the rewritten ones, and is called
  /// only when something was removed.
  void prune(
    VersionVector version, {
    void Function(List<Change> removed, List<Change> rewritten)? onPruned,
  }) {
    _dag.prune(version);
    _store.prune(version, onPruned: onPruned);
  }

  /// The changes after [from], or newer than [fromVersionVector]; every
  /// change when both are `null`. [fromVersionVector] wins when both are set.
  List<Change> exportChanges({
    Set<OperationId>? from,
    VersionVector? fromVersionVector,
  }) {
    if (from == null && fromVersionVector == null) {
      return _store.getAllChanges();
    }
    if (fromVersionVector != null) {
      return _store.exportChangesNewerThan(fromVersionVector);
    }
    return _store.exportChanges(from ?? const {}, _dag);
  }

  /// The changes whose clock is newer than what [versionVector] holds for
  /// their peer, or whose peer it does not hold.
  List<Change> exportChangesNewerThan(VersionVector versionVector) =>
      _store.exportChangesNewerThan(versionVector);

  /// The changes of the handler [handlerId], newer than [fromVersionVector]
  /// when it is set.
  List<Change> changesForHandler(
    String handlerId, {
    VersionVector? fromVersionVector,
  }) =>
      _store.changesForHandler(
        handlerId,
        fromVersionVector: fromVersionVector,
      );

  /// How many changes the handler [handlerId] has in the log.
  int changeCountForHandler(String handlerId) =>
      _store.changeCountForHandler(handlerId);

  /// The ids of the handlers with at least one change in the log.
  Iterable<String> get handlerIds => _store.handlerIds;
}
