// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:greyhound_core/src/application/user_settings/app_language.dart';
import 'package:greyhound_core/src/application/user_settings/user_settings_cubit.dart';

/// The user settings, as this device saves them.
///
/// Enums are saved by name, so a new order of their values cannot change a
/// saved choice.
class SavedUserSettings {
  /// Creates the object to save [state].
  SavedUserSettings.fromState(UserSettingsState state)
    : _name = state.name,
      _color = state.color,
      _themeMode = state.themeMode,
      _language = state.language,
      _showLineNumbers = state.showLineNumbers,
      _wordWrap = state.wordWrap,
      _showPlaceholder = state.showPlaceholder,
      _showOthersCursors = state.showOthersCursors,
      _errorReports = state.errorReports;

  /// Reads what [toJson] wrote. A field it cannot read is left out.
  SavedUserSettings.fromJson(Map<String, dynamic> json)
    : _name = _as(json[_nameKey]),
      _color = switch (json[_colorKey]) {
        final int argb => Color(argb),
        _ => null,
      },
      _themeMode = ThemeMode.values.asNameMap()[json[_themeModeKey]],
      _language = AppLanguage.values.asNameMap()[json[_languageKey]],
      _showLineNumbers = _as(json[_showLineNumbersKey]),
      _wordWrap = _as(json[_wordWrapKey]),
      _showPlaceholder = _as(json[_showPlaceholderKey]),
      _showOthersCursors = _as(json[_showOthersCursorsKey]),
      _errorReports = _as(json[_errorReportsKey]);

  static const _nameKey = 'name';
  static const _colorKey = 'color';
  static const _themeModeKey = 'themeMode';
  static const _languageKey = 'language';
  static const _showLineNumbersKey = 'showLineNumbers';
  static const _wordWrapKey = 'wordWrap';
  static const _showPlaceholderKey = 'showPlaceholder';
  static const _showOthersCursorsKey = 'showOthersCursors';
  static const _errorReportsKey = 'errorReports';

  final String? _name;
  final Color? _color;
  final ThemeMode? _themeMode;
  final AppLanguage? _language;
  final bool? _showLineNumbers;
  final bool? _wordWrap;
  final bool? _showPlaceholder;
  final bool? _showOthersCursors;
  final bool? _errorReports;

  /// These settings, with the fields left out taken from [fallback].
  UserSettingsState toState(UserSettingsState fallback) => fallback.copyWith(
    name: _name,
    color: _color,
    themeMode: _themeMode,
    language: _language,
    showLineNumbers: _showLineNumbers,
    wordWrap: _wordWrap,
    showPlaceholder: _showPlaceholder,
    showOthersCursors: _showOthersCursors,
    errorReports: _errorReports,
  );

  /// What [SavedUserSettings.fromJson] reads.
  Map<String, dynamic> toJson() => {
    _nameKey: _name,
    _colorKey: _color?.toARGB32(),
    _themeModeKey: _themeMode?.name,
    _languageKey: _language?.name,
    _showLineNumbersKey: _showLineNumbers,
    _wordWrapKey: _wordWrap,
    _showPlaceholderKey: _showPlaceholder,
    _showOthersCursorsKey: _showOthersCursors,
    _errorReportsKey: _errorReports,
  };

  static T? _as<T>(Object? value) => value is T ? value : null;
}
