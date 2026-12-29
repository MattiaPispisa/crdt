// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:math';

import 'package:crdt_lf_sync/relay_server.dart';
import 'package:greyhound_worker/greyhound_worker.dart';

typedef _Meta = ({int seq, int snapChunks});

/// The [RelayStore] of one room, kept in a [KeyValueStorage].
///
/// Another room id throws a [StateError].
class RoomRelayStore implements RelayStore {
  /// Holds the room [roomId].
  ///
  /// While [isRestoring] returns `true`, every read is empty.
  RoomRelayStore(
    this._storage, {
    required String roomId,
    required bool Function() isRestoring,
  })  : _roomId = roomId,
        _isRestoring = isRestoring;

  // Stored rooms use this format: keep it. The `upToSeq` of the snapshot is
  // derived from the log, and has no key of its own.
  static const _metaKey = 'meta';
  static const _snapPrefix = 'snap:';
  static const _logPrefix = 'log:';
  static const _snapChunkSize = 100000;
  static const _seqDigits = 10;

  final KeyValueStorage _storage;
  final String _roomId;
  // A restore throws its answers away, and each row read counts in the quota.
  final bool Function() _isRestoring;

  // No method awaits: nothing runs between a check and its write.

  @override
  Future<int> append(String roomId, List<String> blobs) async {
    _checkRoom(roomId);
    final meta = _readMeta();
    if (blobs.isEmpty) {
      return meta.seq;
    }
    return _storage.transaction(() {
      var seq = meta.seq;
      for (final blob in blobs) {
        seq += 1;
        _storage.put(_logKey(seq), blob);
      }
      _writeMeta((seq: seq, snapChunks: meta.snapChunks));
      return seq;
    });
  }

  @override
  Future<List<RelayLogEntry>> readLog(
    String roomId, {
    int afterSeq = 0,
  }) async {
    _checkRoom(roomId);
    if (_isRestoring()) {
      return const [];
    }
    return [
      for (final MapEntry(:key, :value)
          in _storage.list(prefix: _logPrefix).entries)
        if (_seqOf(key) > afterSeq)
          RelayLogEntry(seq: _seqOf(key), blob: value as String),
    ];
  }

  @override
  Future<int> logLength(String roomId) async {
    _checkRoom(roomId);
    if (_isRestoring()) {
      return 0;
    }
    final meta = _readMeta();
    return meta.seq - _coveredSeq(meta);
  }

  @override
  Future<int> lastSeq(String roomId) async {
    _checkRoom(roomId);
    return _isRestoring() ? 0 : _readMeta().seq;
  }

  @override
  Future<RelaySnapshotRecord?> getSnapshot(String roomId) async {
    _checkRoom(roomId);
    if (_isRestoring()) {
      return null;
    }
    final meta = _readMeta();
    if (meta.snapChunks == 0) {
      return null;
    }
    return RelaySnapshotRecord(
      blob: [
        for (var i = 0; i < meta.snapChunks; i += 1)
          _storage.get('$_snapPrefix$i') as String? ?? '',
      ].join(),
      upToSeq: _coveredSeq(meta),
    );
  }

  @override
  Future<void> saveSnapshot(String roomId, RelaySnapshotRecord snapshot) async {
    _checkRoom(roomId);
    final RelaySnapshotRecord(:blob, :upToSeq) = snapshot;
    final meta = _readMeta();
    final covered = _coveredSeq(meta);
    if (upToSeq < covered || upToSeq > meta.seq) {
      return;
    }
    // At least one chunk: zero chunks means no snapshot.
    final chunks = max(1, (blob.length / _snapChunkSize).ceil());
    _storage.transaction(() {
      for (var i = 0; i < chunks; i += 1) {
        final start = i * _snapChunkSize;
        _storage.put(
          '$_snapPrefix$i',
          blob.substring(start, min(start + _snapChunkSize, blob.length)),
        );
      }
      for (var i = chunks; i < meta.snapChunks; i += 1) {
        _storage.delete('$_snapPrefix$i');
      }
      _writeMeta((seq: meta.seq, snapChunks: chunks));
      for (var seq = covered + 1; seq <= upToSeq; seq += 1) {
        _storage.delete(_logKey(seq));
      }
    });
  }

  @override
  Future<Set<String>> get roomIds async =>
      _isRestoring() || _storage.get(_metaKey) == null ? {} : {_roomId};

  @override
  Future<void> deleteRoom(String roomId) async {
    _checkRoom(roomId);
    _storage.transaction(() {
      for (final prefix in [_logPrefix, _snapPrefix]) {
        _storage.list(prefix: prefix).keys.forEach(_storage.delete);
      }
      _storage.delete(_metaKey);
    });
  }

  void _checkRoom(String roomId) {
    if (roomId != _roomId) {
      throw StateError('[RoomRelayStore] the store holds another room');
    }
  }

  _Meta _readMeta() {
    final meta = _storage.get(_metaKey) as Map<String, num>?;
    return (
      seq: meta?['seq']?.toInt() ?? 0,
      snapChunks: meta?['snapChunks']?.toInt() ?? 0,
    );
  }

  void _writeMeta(_Meta meta) => _storage.put(
        _metaKey,
        {'seq': meta.seq, 'snapChunks': meta.snapChunks},
      );

  /// The last sequence number that is no longer in the log.
  int _coveredSeq(_Meta meta) {
    final first = _storage.list(prefix: _logPrefix, limit: 1).keys.firstOrNull;
    return first == null ? meta.seq : _seqOf(first) - 1;
  }

  static String _logKey(int seq) =>
      '$_logPrefix${'$seq'.padLeft(_seqDigits, '0')}';

  static int _seqOf(String logKey) =>
      int.parse(logKey.substring(_logPrefix.length));
}
