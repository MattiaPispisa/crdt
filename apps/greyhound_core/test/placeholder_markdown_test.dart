// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/l10n/gen/app_l10n.dart';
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

  test('the welcome text is written in every language of the app', () {
    final texts = {
      for (final locale in AppL10n.supportedLocales)
        placeholderMarkdown(locale, config: testConfig),
    };

    expect(texts, hasLength(AppL10n.supportedLocales.length));
  });

  test('a language without a welcome text reads the English one', () {
    expect(
      placeholderMarkdown(const Locale('nl'), config: otherConfig),
      placeholderMarkdown(const Locale('en'), config: otherConfig),
    );
  });
}
