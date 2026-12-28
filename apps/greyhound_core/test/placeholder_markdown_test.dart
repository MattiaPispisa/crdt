// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/l10n/placeholder_markdown.dart';

import 'helpers/test_config.dart';

void main() {
  test('the welcome text opens with the name and the intro of the app', () {
    expect(
      placeholderMarkdown(const Locale('en'), config: otherConfig),
      startsWith('# Other App\n\nPeers talk to each other.\n\n![crdt_lf]('),
    );
    expect(
      placeholderMarkdown(const Locale('it'), config: otherConfig),
      startsWith('# Other App\n\nI peer si parlano.\n\n![crdt_lf]('),
    );
  });

  test('the welcome text is written in every one of these languages', () {
    const languages = ['en', 'it', 'de', 'es', 'fr'];
    final texts = {
      for (final language in languages)
        placeholderMarkdown(Locale(language), config: testConfig),
    };

    expect(texts, hasLength(languages.length));
  });

  test('a language without a welcome text reads the English one', () {
    expect(
      placeholderMarkdown(const Locale('nl'), config: otherConfig),
      placeholderMarkdown(const Locale('en'), config: otherConfig),
    );
  });
}
