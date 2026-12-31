// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'saved_user_settings.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SavedUserSettings _$SavedUserSettingsFromJson(Map<String, dynamic> json) =>
    SavedUserSettings(
      name: json['name'] as String?,
      color: (json['color'] as num?)?.toInt(),
      themeMode: $enumDecodeNullable(
        _$ThemeModeEnumMap,
        json['themeMode'],
        unknownValue: JsonKey.nullForUndefinedEnumValue,
      ),
      language: $enumDecodeNullable(
        _$AppLanguageEnumMap,
        json['language'],
        unknownValue: JsonKey.nullForUndefinedEnumValue,
      ),
      showLineNumbers: json['showLineNumbers'] as bool?,
      wordWrap: json['wordWrap'] as bool?,
      showPlaceholder: json['showPlaceholder'] as bool?,
      showOthersCursors: json['showOthersCursors'] as bool?,
      errorReports: json['errorReports'] as bool?,
    );

Map<String, dynamic> _$SavedUserSettingsToJson(SavedUserSettings instance) =>
    <String, dynamic>{
      'name': instance.name,
      'color': instance.color,
      'themeMode': _$ThemeModeEnumMap[instance.themeMode],
      'language': _$AppLanguageEnumMap[instance.language],
      'showLineNumbers': instance.showLineNumbers,
      'wordWrap': instance.wordWrap,
      'showPlaceholder': instance.showPlaceholder,
      'showOthersCursors': instance.showOthersCursors,
      'errorReports': instance.errorReports,
    };

const _$ThemeModeEnumMap = {
  ThemeMode.system: 'system',
  ThemeMode.light: 'light',
  ThemeMode.dark: 'dark',
};

const _$AppLanguageEnumMap = {
  AppLanguage.system: 'system',
  AppLanguage.english: 'english',
  AppLanguage.spanish: 'spanish',
  AppLanguage.french: 'french',
  AppLanguage.german: 'german',
  AppLanguage.italian: 'italian',
  AppLanguage.portuguese: 'portuguese',
};
