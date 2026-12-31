// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'room_attachment.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

RoomAttachment _$RoomAttachmentFromJson(Map<String, dynamic> json) =>
    RoomAttachment(
      id: json['id'] as String,
      room: json['room'] as String,
      at: (json['at'] as num).toInt(),
      address: json['address'] as String?,
      opening: json['opening'] as Map<String, dynamic>?,
      presence: json['presence'] as Map<String, dynamic>?,
      data: json['data'] as Map<String, dynamic>?,
    );

Map<String, dynamic> _$RoomAttachmentToJson(RoomAttachment instance) =>
    <String, dynamic>{
      'id': instance.id,
      'room': instance.room,
      'at': instance.at,
      'address': instance.address,
      'opening': instance.opening,
      'presence': instance.presence,
      'data': instance.data,
    };
