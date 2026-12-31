// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'saved_error_reports.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SavedErrorReports _$SavedErrorReportsFromJson(Map<String, dynamic> json) =>
    SavedErrorReports(
      day: DateTime.parse(json['day'] as String),
      keys:
          (json['keys'] as List<dynamic>?)?.map((e) => e as String).toList() ??
          const [],
    );

Map<String, dynamic> _$SavedErrorReportsToJson(SavedErrorReports instance) =>
    <String, dynamic>{
      'day': instance.day.toIso8601String(),
      'keys': instance.keys,
    };
