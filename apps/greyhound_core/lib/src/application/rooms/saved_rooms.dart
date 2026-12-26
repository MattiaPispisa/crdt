// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_core/src/application/room/room.dart';
import 'package:greyhound_core/src/application/room/room_id.dart';

/// The recent rooms, as this device saves them.
class SavedRooms {
  /// Creates the object to save [rooms]. The ones that are not recent are left
  /// out.
  const SavedRooms(this.rooms);

  /// Reads what [toJson] wrote, skipping the rooms it cannot read.
  factory SavedRooms.fromJson(Map<Object?, Object?> json) {
    final rooms = json[_roomsKey];
    return SavedRooms([
      if (rooms is List)
        for (final Object? room in rooms)
          // An id this app would never have created comes from a hand-edited
          // or corrupted payload, and the route would reject it.
          if (room case {
            _idKey: final String id,
            _openedAtKey: final int openedAt,
          } when parseRoomId(id) != null)
            Room(
              id: id,
              openedAt: DateTime.fromMillisecondsSinceEpoch(
                openedAt,
                isUtc: true,
              ),
            ),
    ]);
  }

  static const _roomsKey = 'recentRooms';
  static const _idKey = 'roomId';
  static const _openedAtKey = 'openedAt';

  /// The rooms, in the order they are saved.
  final List<Room> rooms;

  /// What [SavedRooms.fromJson] reads.
  Map<String, dynamic> toJson() => {
    _roomsKey: [
      for (final room in rooms)
        if (room.openedAt case final openedAt?)
          {_idKey: room.id, _openedAtKey: openedAt.millisecondsSinceEpoch},
    ],
  };
}
