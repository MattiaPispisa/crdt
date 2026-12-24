// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:en_logger/en_logger.dart';
import 'package:flutter/foundation.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';

const _stalledAfter = Duration(seconds: 5);

/// The rooms kept on this device, and their deletion.
///
/// One instance serves the whole app, so a deletion goes on after the page
/// that asked for it is gone. On the web it waits until every other tab closes
/// the room. It notifies its listeners when a getter changes.
class RoomLibrary extends ChangeNotifier {
  /// Creates a library over the storage of the registered [GreyhoundConfig].
  RoomLibrary() : _stored = {}, _pending = {}, _stalled = {}, _closing = {};

  Set<String> _stored;
  final Map<String, Future<bool>> _pending;
  final Set<String> _stalled;
  final Map<String, Future<void>> _closing;

  Future<CRDTStorageBackend>? _backend;
  int _backendUsers = 0;

  /// The rooms found in the storage by the last [loadStoredRooms].
  ///
  /// Ids that [parseRoomId] rejects are left out.
  Set<String> get storedRoomIds => Set.unmodifiable(_stored);

  /// Whether [roomId] is being deleted. Such a room must not be opened.
  bool isDeleting(String roomId) => _pending.containsKey(roomId);

  /// Whether the deletion of [roomId] is taking long, usually because another
  /// tab has the room open.
  bool isStalled(String roomId) => _stalled.contains(roomId);

  /// Reads [storedRoomIds] from the storage. A failure is logged, and the
  /// last value stays.
  Future<void> loadStoredRooms() async {
    try {
      final ids = await _withBackend((backend) => backend.documentIds);
      _stored = {
        for (final id in ids)
          if (parseRoomId(id) != null) id,
      };
      notifyListeners();
    } catch (error, stackTrace) {
      _logger.error(
        'Cannot list the stored rooms',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Deletes [roomId] from the storage, then runs
  /// [GreyhoundConfig.onRoomDeleted] and [forget].
  ///
  /// Returns `false` when it failed: [forget] is skipped, and calling this
  /// again retries. It cannot be cancelled. A call for a room already being
  /// deleted returns the pending result.
  Future<bool> delete(String roomId, {required VoidCallback forget}) {
    final pending = _pending[roomId];
    if (pending != null) {
      return pending;
    }
    final deletion = _pending[roomId] = _delete(roomId, forget);
    notifyListeners();
    return deletion;
  }

  /// Makes [delete] wait for [closing] before it deletes [roomId].
  void trackClosing(String roomId, Future<void> closing) {
    final all = Future.wait([
      ?_closing[roomId],
      closing.catchError((Object error, StackTrace stackTrace) {
        _logger.error(
          'Closing room $roomId failed',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    ]);
    _closing[roomId] = all;
  }

  Future<bool> _delete(String roomId, VoidCallback forget) async {
    final stalled = Timer(_stalledAfter, () {
      _logger.warning('Deletion of room $roomId is waiting');
      _stalled.add(roomId);
      notifyListeners();
    });
    var deleted = false;
    try {
      await _closing[roomId];
      await _withBackend((backend) => backend.deleteDocument(roomId));
      await getIt<GreyhoundConfig>().onRoomDeleted(roomId);
      deleted = true;
    } catch (error, stackTrace) {
      _logger.error(
        'Cannot delete room $roomId',
        error: error,
        stackTrace: stackTrace,
      );
    }

    stalled.cancel();
    _stalled.remove(roomId);
    // Its value is this one: nothing to wait for.
    unawaited(_pending.remove(roomId));
    if (deleted) {
      _logger.info('Room $roomId deleted');
      _stored.remove(roomId);
      // Awaited above already.
      unawaited(_closing.remove(roomId));
      forget();
    }
    notifyListeners();
    return deleted;
  }

  // One backend for all the calls in progress, closed after the last one: a
  // deletion still writes to it after the browser lets the room go.
  Future<T> _withBackend<T>(
    FutureOr<T> Function(CRDTStorageBackend backend) body,
  ) async {
    _backendUsers++;
    final opening = _backend ??= getIt<GreyhoundConfig>().openRoomStorage();
    CRDTStorageBackend? backend;
    try {
      backend = await opening;
      return await body(backend);
    } finally {
      if (--_backendUsers == 0) {
        _backend = null;
        await backend?.close();
      }
    }
  }

  EnLogger get _logger => loggerFor(LogScope.room);
}
