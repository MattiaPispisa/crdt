// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/widgets.dart';

import 'package:greyhound_core/l10n/gen/app_l10n.dart';

/// Shorthands for the closest [Localizations].
extension AppL10nContext on BuildContext {
  /// The translations for the locale this subtree is rendered in.
  AppL10n get l10n => AppL10n.of(this);

  /// The locale this subtree is rendered in.
  Locale get locale => Localizations.localeOf(this);
}
