// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_core/greyhound_core.dart';
import 'package:json_annotation/json_annotation.dart';

part 'saved_room_key.g.dart';

/// The key of a room, as this device saves it: the password is in clear.
@JsonSerializable()
class SavedRoomKey {
  /// Creates the object to save.
  const SavedRoomKey({required this.password, required this.token});

  /// Creates the object to save [key].
  SavedRoomKey.fromKey(RoomKey key)
    : this(password: key.password, token: key.token);

  /// Reads what [toJson] wrote.
  factory SavedRoomKey.fromJson(Map<String, dynamic> json) =>
      _$SavedRoomKeyFromJson(json);

  /// See [RoomKey.password].
  final String password;

  /// See [RoomKey.token].
  final String token;

  /// The key.
  RoomKey toKey() => RoomKey(password: password, token: token);

  /// What [SavedRoomKey.fromJson] reads.
  Map<String, dynamic> toJson() => _$SavedRoomKeyToJson(this);
}
