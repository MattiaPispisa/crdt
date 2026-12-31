// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'peer_state.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PeerState _$PeerStateFromJson(Map<String, dynamic> json) => PeerState(
  name: json['name'] as String? ?? 'anonymous',
  color: json['color'] == null
      ? PeerState._defaultColor()
      : Color((json['color'] as num).toInt()),
  cursor: json['cursor'] == null
      ? null
      : PeerCursor.fromJson(json['cursor'] as Map<String, dynamic>),
);

Map<String, dynamic> _$PeerStateToJson(PeerState instance) => <String, dynamic>{
  'name': instance.name,
  'color': PeerState._argbOf(instance.color),
  'cursor': instance.cursor?.toJson(),
};

PeerCursor _$PeerCursorFromJson(Map<String, dynamic> json) => PeerCursor(
  base: FugueElementID.fromJson(json['base'] as Map<String, dynamic>),
  extent: json['extent'] == null
      ? null
      : FugueElementID.fromJson(json['extent'] as Map<String, dynamic>),
);

Map<String, dynamic> _$PeerCursorToJson(PeerCursor instance) =>
    <String, dynamic>{
      'base': instance.base.toJson(),
      'extent': ?instance.extent?.toJson(),
    };
