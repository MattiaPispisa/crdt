// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

part of 'user_settings_cubit.dart';

/// The persisted preferences of the local user.
class UserSettingsState extends Equatable {
  /// Creates settings with every field given.
  const UserSettingsState({
    required this.name,
    required this.color,
    required this.themeMode,
    required this.language,
    required this.showLineNumbers,
    required this.wordWrap,
    required this.showPlaceholder,
    required this.showOthersCursors,
    this.errorReports,
  });

  /// The settings of a first visit: no name yet, a random palette color so two
  /// peers rarely collide, the platform's own light/dark and language
  /// preferences, and the editor defaults (no gutter, lines wrapped, welcome
  /// document shown).
  factory UserSettingsState.initial() {
    return UserSettingsState(
      name: '',
      color: kAvatarPalette[Random().nextInt(kAvatarPalette.length)],
      themeMode: ThemeMode.system,
      language: AppLanguage.system,
      showLineNumbers: false,
      wordWrap: true,
      showPlaceholder: true,
      showOthersCursors: true,
    );
  }

  /// The name the user typed, empty until they pick one.
  final String name;

  /// The color of this peer's cursor and avatar: one of [kAvatarPalette] or a
  /// free choice.
  final Color color;

  /// Whether the app follows the system theme or is forced light/dark.
  final ThemeMode themeMode;

  /// Whether the app follows the system language or is forced to one.
  final AppLanguage language;

  /// Whether the editor draws a line-number gutter next to the source.
  final bool showLineNumbers;

  /// Whether long editor lines wrap at the pane edge.
  ///
  /// When `false` a line runs as far as it needs to and the editor scrolls
  /// sideways.
  final bool wordWrap;

  /// Whether an empty room shows the welcome document, in the editor and in
  /// the preview.
  final bool showPlaceholder;

  /// Whether the editor draws the cursors of the other peers.
  final bool showOthersCursors;

  /// Whether the user agreed to send error reports; `null` before the answer.
  final bool? errorReports;

  /// [name], or [kDefaultUserName] while the user has not picked one.
  String get displayName => name.trim().isEmpty ? kDefaultUserName : name;

  /// A copy of these settings with the given fields replaced.
  UserSettingsState copyWith({
    String? name,
    Color? color,
    ThemeMode? themeMode,
    AppLanguage? language,
    bool? showLineNumbers,
    bool? wordWrap,
    bool? showPlaceholder,
    bool? showOthersCursors,
    bool? errorReports,
  }) {
    return UserSettingsState(
      name: name ?? this.name,
      color: color ?? this.color,
      themeMode: themeMode ?? this.themeMode,
      language: language ?? this.language,
      showLineNumbers: showLineNumbers ?? this.showLineNumbers,
      wordWrap: wordWrap ?? this.wordWrap,
      showPlaceholder: showPlaceholder ?? this.showPlaceholder,
      showOthersCursors: showOthersCursors ?? this.showOthersCursors,
      errorReports: errorReports ?? this.errorReports,
    );
  }

  @override
  List<Object?> get props => [
    name,
    color,
    themeMode,
    language,
    showLineNumbers,
    wordWrap,
    showPlaceholder,
    showOthersCursors,
    errorReports,
  ];
}
