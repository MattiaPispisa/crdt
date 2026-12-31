// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:greyhound_core/greyhound_core.dart';
import 'package:hive/hive.dart';

import 'package:ninja_greyhound_client/saved_room_key.dart';

// Its name is its own: on the web both greyhound apps share one origin.
const _boxName = 'ninja_room_keys';

/// Keeps the keys of the rooms on this device, one entry per room.
///
/// They are not encrypted.
class RoomKeyStore {
  /// Creates a store over the Hive box of the keys.
  RoomKeyStore() : _last = Future.value();

  Future<void> _last;

  /// The key of [roomId], if any.
  Future<RoomKey?> read(String roomId) => _withBox((box) {
    final saved = box.get(roomId);
    return saved is Map ? SavedRoomKey.fromJson(saved.cast()).toKey() : null;
  });

  /// Keeps [key] as the key of [roomId].
  Future<void> write(String roomId, RoomKey key) =>
      _withBox((box) => box.put(roomId, SavedRoomKey.fromKey(key).toJson()));

  /// Deletes the key of [roomId], if any.
  Future<void> delete(String roomId) => _withBox((box) => box.delete(roomId));

  // An open box never sees what another tab writes, so each call opens it
  // again. One call at a time: Hive shares one box among all of them.
  Future<T> _withBox<T>(FutureOr<T> Function(Box<Object?> box) body) {
    final result = _last.then((_) async {
      final box = await Hive.openBox<Object?>(_boxName);
      try {
        return await body(box);
      } finally {
        await box.close();
      }
    });
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }
}
