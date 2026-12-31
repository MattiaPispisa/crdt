// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'saved_rooms.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SavedRooms _$SavedRoomsFromJson(Map json) => SavedRooms(
  rooms:
      (json['recentRooms'] as List<dynamic>?)
          ?.map((e) => SavedRoom.fromJson(e as Map))
          .toList() ??
      const [],
);

Map<String, dynamic> _$SavedRoomsToJson(SavedRooms instance) =>
    <String, dynamic>{
      'recentRooms': instance.rooms.map((e) => e.toJson()).toList(),
    };

SavedRoom _$SavedRoomFromJson(Map json) => SavedRoom(
  roomId: json['roomId'] as String,
  openedAt: (json['openedAt'] as num).toInt(),
);

Map<String, dynamic> _$SavedRoomToJson(SavedRoom instance) => <String, dynamic>{
  'roomId': instance.roomId,
  'openedAt': instance.openedAt,
};
