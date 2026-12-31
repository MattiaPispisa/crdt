// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:math';

import 'package:en_logger/en_logger.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';
import 'package:greyhound_core/src/application/user_settings/app_language.dart';
import 'package:greyhound_core/src/application/user_settings/saved_user_settings.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';

part 'user_settings_state.dart';

/// The user's preferences, persisted across sessions: who they are in a room
/// (name, color) and how the app looks (theme mode, language).
///
/// Restored synchronously when constructed, so the first frame already renders
/// the stored theme and language, and prefills the home screen.
class UserSettingsCubit extends HydratedCubit<UserSettingsState> {
  /// Starts from the persisted settings, or from [UserSettingsState.initial]
  /// on a first visit.
  ///
  /// [storage] overrides the global `HydratedBloc.storage`, which tests use to
  /// stay off the real disk.
  UserSettingsCubit({required GreyhoundConfig config, super.storage})
    : _config = config,
      _logger = loggerFor(LogScope.settings),
      super(UserSettingsState.initial());

  final GreyhoundConfig _config;
  final EnLogger _logger;

  /// The storage key.
  ///
  /// Pinned instead of inherited: the default is `runtimeType.toString()`,
  /// which dart2js minifies on a web release build — the key would then change
  /// from build to build and silently drop everyone's settings.
  @override
  String get storagePrefix => _config.settingsKey;

  /// Sets the display name shown to the other peers of a room.
  void setName(String name) => emit(state.copyWith(name: name));

  /// Sets the color of this peer's cursor and avatar.
  void setColor(Color color) {
    _logger.info('Color: ${color.toARGB32().toRadixString(16)}');
    emit(state.copyWith(color: color));
  }

  /// Sets whether the app follows the system theme or is forced light/dark.
  void setThemeMode(ThemeMode mode) {
    _logger.info('Theme mode: ${mode.name}');
    emit(state.copyWith(themeMode: mode));
  }

  /// Sets the language the app is shown in.
  void setLanguage(AppLanguage language) {
    _logger.info('Language: ${language.name}');
    emit(state.copyWith(language: language));
  }

  /// Sets whether the editor draws a line-number gutter.
  void setShowLineNumbers({required bool value}) {
    _logger.info('Line numbers: $value');
    emit(state.copyWith(showLineNumbers: value));
  }

  /// Sets whether long editor lines wrap at the pane edge.
  void setWordWrap({required bool value}) {
    _logger.info('Word wrap: $value');
    emit(state.copyWith(wordWrap: value));
  }

  /// Sets whether an empty room shows the welcome document.
  void setShowPlaceholder({required bool value}) {
    _logger.info('Markdown preview: $value');
    emit(state.copyWith(showPlaceholder: value));
  }

  /// Sets whether the editor draws the cursors of the other peers.
  void setShowOthersCursors({required bool value}) {
    _logger.info('Cursors of the others: $value');
    emit(state.copyWith(showOthersCursors: value));
  }

  /// Sets whether the app can send error reports.
  void setErrorReports({required bool value}) {
    _logger.info('Error reports: $value');
    emit(state.copyWith(errorReports: value));
    applyErrorReports();
  }

  /// Turns the error reports of the app loggers on or off, as the user chose.
  void applyErrorReports() => _logger.applyConfig(
    appLoggerConfig(errorReports: state.errorReports ?? false),
  );

  @override
  UserSettingsState fromJson(Map<String, dynamic> json) =>
      SavedUserSettings.fromJson(json).toState(UserSettingsState.initial());

  @override
  Map<String, dynamic> toJson(UserSettingsState state) =>
      SavedUserSettings.fromState(state).toJson();
}
