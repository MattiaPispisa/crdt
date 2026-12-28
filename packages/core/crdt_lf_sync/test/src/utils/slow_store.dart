// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/relay_server.dart';

import 'slow_calls.dart';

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
class SlowStore extends InMemoryRelayStore with SlowCalls<StoreCall> {
  @override
  Future<int> append(String roomId, List<String> blobs) =>
      slowly(StoreCall.append, () => super.append(roomId, blobs));

  @override
  Future<List<RelayLogEntry>> readLog(String roomId, {int afterSeq = 0}) =>
      slowly(
        StoreCall.readLog,
        () => super.readLog(roomId, afterSeq: afterSeq),
      );

  @override
  Future<int> logLength(String roomId) =>
      slowly(StoreCall.logLength, () => super.logLength(roomId));

  @override
  Future<int> lastSeq(String roomId) =>
      slowly(StoreCall.lastSeq, () => super.lastSeq(roomId));

  @override
  Future<RelaySnapshotRecord?> getSnapshot(String roomId) =>
      slowly(StoreCall.getSnapshot, () => super.getSnapshot(roomId));

  @override
  Future<void> saveSnapshot(String roomId, RelaySnapshotRecord snapshot) =>
      slowly(
        StoreCall.saveSnapshot,
        () => super.saveSnapshot(roomId, snapshot),
      );
}
