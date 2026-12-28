// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/relay_server.dart';

/// The calls of a [RelayStore] that a [SlowStore] can hold up.
enum StoreCall {
  append,
  readLog,
  logLength,
  lastSeq,
  getSnapshot,
  saveSnapshot
}

/// A store whose calls take time, as those of a database.
///
/// A test gives a call something to do [before] or [after] it reads or
/// writes: wait, throw, or change the room meanwhile.
class SlowStore extends InMemoryRelayStore {
  SlowStore()
      : before = {},
        after = {};

  final Map<StoreCall, FutureOr<void> Function()> before;
  final Map<StoreCall, FutureOr<void> Function()> after;

  /// Runs [action] in the first call among [hooks] to [call], and only there.
  static void once(
    Map<StoreCall, FutureOr<void> Function()> hooks,
    StoreCall call,
    FutureOr<void> Function() action,
  ) {
    hooks[call] = () {
      hooks.remove(call);
      return action();
    };
  }

  Future<T> _run<T>(StoreCall call, Future<T> Function() body) async {
    await before[call]?.call();
    final result = await body();
    await after[call]?.call();
    return result;
  }

  @override
  Future<int> append(String roomId, List<String> blobs) =>
      _run(StoreCall.append, () => super.append(roomId, blobs));

  @override
  Future<List<RelayLogEntry>> readLog(String roomId, {int afterSeq = 0}) =>
      _run(StoreCall.readLog, () => super.readLog(roomId, afterSeq: afterSeq));

  @override
  Future<int> logLength(String roomId) =>
      _run(StoreCall.logLength, () => super.logLength(roomId));

  @override
  Future<int> lastSeq(String roomId) =>
      _run(StoreCall.lastSeq, () => super.lastSeq(roomId));

  @override
  Future<RelaySnapshotRecord?> getSnapshot(String roomId) =>
      _run(StoreCall.getSnapshot, () => super.getSnapshot(roomId));

  @override
  Future<void> saveSnapshot(String roomId, RelaySnapshotRecord snapshot) =>
      _run(StoreCall.saveSnapshot, () => super.saveSnapshot(roomId, snapshot));
}
