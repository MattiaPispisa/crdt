// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

part of 'rooms_cubit.dart';

/// Where the deletion of a [Room] stands. A room under deletion must not be
/// opened.
enum RoomDeletion {
  /// Nobody asked for it, or it failed.
  none,

  /// It is running.
  running,

  /// It is taking long, usually because another tab has the room open.
  stalled;

  /// Whether the deletion is not over yet.
  bool get isPending => this != none;
}

/// A room this device knows.
///
/// The room id is the only name a document has, so a list of rooms is the way
/// back into them.
class Room extends Equatable {
  /// Creates the room named [id].
  const Room({
    required this.id,
    this.openedAt,
    this.deletion = RoomDeletion.none,
  });

  /// The id of the room. It is also the document id.
  final String id;

  /// When the room was last opened, in UTC; `null` for a room found only in
  /// the storage.
  final DateTime? openedAt;

  /// Where the deletion of the room stands.
  final RoomDeletion deletion;

  /// Whether this device remembers opening the room.
  bool get isRecent => openedAt != null;

  Room _withDeletion(RoomDeletion deletion) =>
      Room(id: id, openedAt: openedAt, deletion: deletion);

  @override
  List<Object?> get props => [id, openedAt, deletion];
}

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
