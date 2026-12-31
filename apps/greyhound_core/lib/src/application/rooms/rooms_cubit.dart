// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:en_logger/en_logger.dart';
import 'package:equatable/equatable.dart';
import 'package:greyhound_core/src/application/room/room.dart';
import 'package:greyhound_core/src/application/room/room_id.dart';
import 'package:greyhound_core/src/application/rooms/saved_rooms.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';

part 'rooms_state.dart';

const _stalledAfter = Duration(seconds: 5);

/// The rooms of this device: which ones it opened, which ones its storage
/// keeps, and their deletion.
///
/// Only the recent rooms are persisted, the others are read again by
/// [loadStored].
///
/// One instance serves the whole app, so a deletion goes on after the page
/// that asked for it is gone. On the web it waits until every other tab closes
/// the room.
class RoomsCubit extends HydratedCubit<RoomsState> {
  /// Starts from the persisted rooms.
  ///
  /// On its first run it takes the rooms an older version saved in the user
  /// settings. Create it before the `UserSettingsCubit`, which drops them.
  ///
  /// [storage] overrides the global `HydratedBloc.storage`.
  RoomsCubit({required GreyhoundConfig config, super.storage})
    : _config = config,
      _logger = loggerFor(LogScope.room),
      _deletions = {},
      _closing = {},
      _backendUsers = 0,
      super(
        _savedInSettings(storage ?? HydratedBloc.storage, config.settingsKey),
      );

  final GreyhoundConfig _config;
  final EnLogger _logger;
  final Map<String, Future<bool>> _deletions;
  final Map<String, Future<void>> _closing;

  Future<CRDTStorageBackend>? _backend;
  int _backendUsers;

  // Pinned for the reason given in `UserSettingsCubit.storagePrefix`.
  @override
  String get storagePrefix => '${_config.settingsKey}.rooms';

  /// Marks [roomId] as the room opened last.
  void markOpened(String roomId) {
    _logger.info('Room $roomId added to the recent rooms');
    _emitRooms([
      Room(
        id: roomId,
        openedAt: clock.now().toUtc(),
        // A room can be left, and deleted, before it finished opening.
        deletion: state.deletionOf(roomId),
      ),
      ..._without(roomId),
    ]);
  }

  /// Reads the rooms the storage keeps. A failure is logged, and the state
  /// stays.
  ///
  /// Ids that [parseRoomId] rejects are left out.
  Future<void> loadStored() async {
    try {
      final stored = await _withBackend((backend) => backend.documentIds);
      final kept = [
        for (final room in state.rooms)
          if (room.isRecent || room.deletion.isPending) room,
      ];
      final known = {for (final room in kept) room.id};
      final others = [
        for (final id in stored)
          if (parseRoomId(id) != null && !known.contains(id)) id,
      ]..sort();
      _emitRooms([...kept, for (final id in others) Room(id: id)]);
    } catch (error, stackTrace) {
      _logger.error(
        'Cannot list the stored rooms',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Deletes [roomId] from the storage, runs [GreyhoundConfig.onRoomDeleted]
  /// and removes the room from the state.
  ///
  /// Returns `false` when it failed: the room stays, and calling this again
  /// retries. It cannot be cancelled. A call for a room already being deleted
  /// returns the pending result.
  Future<bool> delete(String roomId) => _deletions[roomId] ??= _delete(roomId);

  /// The closing of [roomId] still in progress, if any. It never fails.
  ///
  /// Open the room after it: the storage may still get its last writes.
  Future<void>? closingOf(String roomId) => _closing[roomId];

  /// Makes [delete] and [closingOf] wait for [closing].
  void trackClosing(String roomId, Future<void> closing) {
    final all = Future.wait([
      ?_closing[roomId],
      closing.catchError((Object error, StackTrace stackTrace) {
        _logger.error(
          'Cannot close room',
          error: error,
          stackTrace: stackTrace,
          tags: {'room': roomId},
        );
      }),
    ]);
    _closing[roomId] = all;
    unawaited(
      all.whenComplete(() {
        if (identical(_closing[roomId], all)) {
          unawaited(_closing.remove(roomId));
        }
      }),
    );
  }

  Future<bool> _delete(String roomId) async {
    _setDeletion(roomId, RoomDeletion.running);
    final stalled = Timer(_stalledAfter, () {
      _logger.warning('Deletion of room $roomId is waiting');
      _setDeletion(roomId, RoomDeletion.stalled);
    });
    var deleted = false;
    try {
      await _closing[roomId];
      await _withBackend((backend) => backend.deleteDocument(roomId));
      await _config.onRoomDeleted(roomId);
      deleted = true;
    } catch (error, stackTrace) {
      _logger.error(
        'Cannot delete room',
        error: error,
        stackTrace: stackTrace,
        tags: {'room': roomId},
      );
    }

    stalled.cancel();
    // Its value is this one: nothing to wait for.
    unawaited(_deletions.remove(roomId));
    if (deleted) {
      _logger.info('Room $roomId deleted');
      _emitRooms(_without(roomId));
    } else {
      _setDeletion(roomId, RoomDeletion.none);
    }
    return deleted;
  }

  void _setDeletion(String roomId, RoomDeletion deletion) => _emitRooms([
    for (final room in state.rooms)
      if (room.id == roomId) room.withDeletion(deletion) else room,
  ]);

  List<Room> _without(String roomId) => [
    for (final room in state.rooms)
      if (room.id != roomId) room,
  ];

  // A deletion can end after the app is gone.
  void _emitRooms(List<Room> rooms) {
    if (!isClosed) {
      emit(RoomsState(List.unmodifiable(rooms)));
    }
  }

  // One backend for all the calls in progress, closed after the last one: a
  // deletion still writes to it after the browser lets the room go.
  Future<T> _withBackend<T>(
    FutureOr<T> Function(CRDTStorageBackend backend) body,
  ) async {
    _backendUsers++;
    final opening = _backend ??= _config.openRoomStorage();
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

  @override
  RoomsState fromJson(Map<String, dynamic> json) =>
      _stateOf(SavedRooms.fromJson(json));

  @override
  Map<String, dynamic> toJson(RoomsState state) => SavedRooms(
    rooms: [
      for (final room in state.recent)
        if (room.openedAt case final openedAt?)
          SavedRoom(roomId: room.id, openedAt: openedAt.millisecondsSinceEpoch),
    ],
  ).toJson();
}

RoomsState _stateOf(SavedRooms saved) => RoomsState([
  for (final room in saved.rooms)
    // The route would reject an id that this app never creates.
    if (parseRoomId(room.roomId) != null)
      Room(
        id: room.roomId,
        openedAt: DateTime.fromMillisecondsSinceEpoch(
          room.openedAt,
          isUtc: true,
        ),
      ),
]);

/// The rooms that versions up to 0.14 saved with the user settings, under
/// [settingsKey].
RoomsState _savedInSettings(Storage storage, String settingsKey) {
  final Object? settings = storage.read(settingsKey);
  return settings is Map
      ? _stateOf(SavedRooms.fromJson(settings))
      : const RoomsState();
}
