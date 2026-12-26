// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:equatable/equatable.dart';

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

  /// A copy of this room with the given [deletion].
  Room withDeletion(RoomDeletion deletion) =>
      Room(id: id, openedAt: openedAt, deletion: deletion);

  @override
  List<Object?> get props => [id, openedAt, deletion];
}
