// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';

import 'package:greyhound_core/greyhound_core.dart';

/// A [MaterialApp] that can resolve [AppL10n], with [home] as its page.
///
/// A bare `MaterialApp` carries only the framework delegates, so any widget
/// reading `context.l10n` throws under it. Defaults to English, so assertions
/// on English text keep reading as they did.
Widget localizedApp(
  Widget home, {
  Locale locale = const Locale('en'),
  ThemeData? theme,
}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: AppL10n.localizationsDelegates,
    supportedLocales: AppL10n.supportedLocales,
    theme: theme,
    home: home,
  );
}
