// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/widgets.dart';

/// A text that an app gives in the languages of the interface.
///
/// For the texts that differ from app to app. The shared ones are in `AppL10n`.
typedef LocalizedText = Localized<String>;

/// A value that an app gives in the languages of the interface.
@immutable
class Localized<T extends Object> {
  /// English is required, as the fallback of the other languages.
  const Localized({
    required this.en,
    this.de,
    this.es,
    this.fr,
    this.it,
    this.pt,
  });

  /// The English value.
  final T en;

  /// The German value; `null` to use [en].
  final T? de;

  /// The Spanish value; `null` to use [en].
  final T? es;

  /// The French value; `null` to use [en].
  final T? fr;

  /// The Italian value; `null` to use [en].
  final T? it;

  /// The Portuguese value; `null` to use [en].
  final T? pt;

  /// The value for the language of [locale], falling back to [en].
  T of(Locale locale) =>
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
