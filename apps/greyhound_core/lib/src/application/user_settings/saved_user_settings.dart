// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:greyhound_core/src/application/user_settings/app_language.dart';
import 'package:greyhound_core/src/application/user_settings/user_settings_cubit.dart';
import 'package:json_annotation/json_annotation.dart';

part 'saved_user_settings.g.dart';

/// The user settings, as this device saves them.
///
/// Enums are saved by name, so a new order of their values cannot change a
/// saved choice.
@JsonSerializable()
class SavedUserSettings {
  /// Creates the object to save.
  const SavedUserSettings({
    this.name,
    this.color,
    this.themeMode,
    this.language,
    this.showLineNumbers,
    this.wordWrap,
    this.showPlaceholder,
    this.showOthersCursors,
    this.errorReports,
  });

  /// Creates the object to save [state].
  SavedUserSettings.fromState(UserSettingsState state)
    : this(
        name: state.name,
        color: state.color.toARGB32(),
        themeMode: state.themeMode,
        language: state.language,
        showLineNumbers: state.showLineNumbers,
        wordWrap: state.wordWrap,
        showPlaceholder: state.showPlaceholder,
        showOthersCursors: state.showOthersCursors,
        errorReports: state.errorReports,
      );

  /// Reads what [toJson] wrote.
  factory SavedUserSettings.fromJson(Map<String, dynamic> json) =>
      _$SavedUserSettingsFromJson(json);

  /// See [UserSettingsState.name].
  final String? name;

  /// See [UserSettingsState.color]; as ARGB.
  final int? color;

  /// See [UserSettingsState.themeMode].
  @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue)
  final ThemeMode? themeMode;

  /// See [UserSettingsState.language].
  @JsonKey(unknownEnumValue: JsonKey.nullForUndefinedEnumValue)
  final AppLanguage? language;

  /// See [UserSettingsState.showLineNumbers].
  final bool? showLineNumbers;

  /// See [UserSettingsState.wordWrap].
  final bool? wordWrap;

  /// See [UserSettingsState.showPlaceholder].
  final bool? showPlaceholder;

  /// See [UserSettingsState.showOthersCursors].
  final bool? showOthersCursors;

  /// See [UserSettingsState.errorReports].
  final bool? errorReports;

  /// These settings, with the missing fields taken from [fallback].
  UserSettingsState toState(UserSettingsState fallback) => fallback.copyWith(
    name: name,
    color: color == null ? null : Color(color!),
    themeMode: themeMode,
    language: language,
    showLineNumbers: showLineNumbers,
    wordWrap: wordWrap,
    showPlaceholder: showPlaceholder,
    showOthersCursors: showOthersCursors,
    errorReports: errorReports,
  );

  /// What [SavedUserSettings.fromJson] reads.
  Map<String, dynamic> toJson() => _$SavedUserSettingsToJson(this);
}
