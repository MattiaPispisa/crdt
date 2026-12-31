// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:json_annotation/json_annotation.dart';

part 'room_attachment.g.dart';

/// What a socket of a room keeps while the Worker hibernates.
@JsonSerializable()
class RoomAttachment {
  /// Creates the object to save.
  const RoomAttachment({
    required this.id,
    required this.room,
    required this.at,
    this.address,
    this.opening,
    this.presence,
    this.data,
  });

  /// Reads what [toJson] wrote.
  factory RoomAttachment.fromJson(Map<String, dynamic> json) =>
      _$RoomAttachmentFromJson(json);

  /// The id of the session on the host.
  final String id;

  /// The room id.
  final String room;

  /// When the last message arrived, in milliseconds since the epoch.
  final int at;

  /// The IP address of the client, when it is kept.
  final String? address;

  /// The opening frame, when the session is open.
  final Map<String, dynamic>? opening;

  /// The presence frame, if any.
  final Map<String, dynamic>? presence;

  /// The values of the app, if any.
  final Map<String, dynamic>? data;

  /// What [RoomAttachment.fromJson] reads.
  Map<String, dynamic> toJson() => _$RoomAttachmentToJson(this);
}
