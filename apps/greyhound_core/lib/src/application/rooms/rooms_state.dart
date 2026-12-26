// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

part of 'rooms_cubit.dart';

/// The rooms this device knows.
class RoomsState extends Equatable {
  /// Creates the state holding [rooms].
  const RoomsState([this.rooms = const []]);

  /// Each room once: the recent ones, last opened first, then the others by
  /// id.
  final List<Room> rooms;

  /// The [rooms] this device remembers opening, last opened first.
  List<Room> get recent => [
    for (final room in rooms)
      if (room.isRecent) room,
  ];

  /// Where the deletion of the room named [id] stands.
  RoomDeletion deletionOf(String id) {
    for (final room in rooms) {
      if (room.id == id) {
        return room.deletion;
      }
    }
    return RoomDeletion.none;
  }

  @override
  List<Object?> get props => [rooms];
}
