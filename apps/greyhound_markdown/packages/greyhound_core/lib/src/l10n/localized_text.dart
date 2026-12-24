// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/widgets.dart';

@immutable
class LocalizedText {
  const LocalizedText({
    required this.en,
    this.de,
    this.es,
    this.fr,
    this.it,
    this.pt,
  });

  final String en;
  final String? de;
  final String? es;
  final String? fr;
  final String? it;
  final String? pt;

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
