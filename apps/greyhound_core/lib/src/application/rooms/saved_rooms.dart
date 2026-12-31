// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:json_annotation/json_annotation.dart';

part 'saved_rooms.g.dart';

/// The recent rooms, as this device saves them.
@JsonSerializable(anyMap: true, explicitToJson: true)
class SavedRooms {
  /// Creates the object to save [rooms].
  const SavedRooms({this.rooms = const []});

  /// Reads what [toJson] wrote.
  factory SavedRooms.fromJson(Map<dynamic, dynamic> json) =>
      _$SavedRoomsFromJson(json);

  /// The rooms, last opened first.
  @JsonKey(name: 'recentRooms')
  final List<SavedRoom> rooms;

  /// What [SavedRooms.fromJson] reads.
  Map<String, dynamic> toJson() => _$SavedRoomsToJson(this);
}

/// A recent room, as this device saves it.
@JsonSerializable(anyMap: true)
class SavedRoom {
  /// Creates the object to save.
  const SavedRoom({required this.roomId, required this.openedAt});

  /// Reads what [toJson] wrote.
  factory SavedRoom.fromJson(Map<dynamic, dynamic> json) =>
      _$SavedRoomFromJson(json);

  /// The id of the room.
  final String roomId;

  /// When the room was last opened, in milliseconds since the epoch.
  final int openedAt;

  /// What [SavedRoom.fromJson] reads.
  Map<String, dynamic> toJson() => _$SavedRoomToJson(this);
}
