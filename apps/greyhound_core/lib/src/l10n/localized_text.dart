// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/widgets.dart';

/// A text that an app gives in the languages of the interface.
///
/// For the texts that differ from app to app. The shared ones are in `AppL10n`.
@immutable
class LocalizedText {
  /// English is required, as the fallback of the other languages.
  const LocalizedText({
    required this.en,
    this.de,
    this.es,
    this.fr,
    this.it,
    this.pt,
  });

  /// The English text.
  final String en;

  /// The German text; `null` to use [en].
  final String? de;

  /// The Spanish text; `null` to use [en].
  final String? es;

  /// The French text; `null` to use [en].
  final String? fr;

  /// The Italian text; `null` to use [en].
  final String? it;

  /// The Portuguese text; `null` to use [en].
  final String? pt;

  /// The text for the language of [locale], falling back to [en].
  String of(Locale locale) =>
      switch (locale.languageCode) {
        'de' => de,
        'es' => es,
        'fr' => fr,
        'it' => it,
        'pt' => pt,
        _ => en,
      } ??
      en;
}
