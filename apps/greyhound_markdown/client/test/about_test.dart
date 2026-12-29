// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:greyhound_markdown_client/config.dart';
import 'package:rich_i18n/rich_i18n.dart';

/// The lines of [about], in the order of the page.
List<String> _lines(AboutText about) => [
  ...about.intro,
  for (final section in about.sections) ...[section.title, ...section.points],
  about.closing,
];

/// What a reader sees of [markup].
String _read(String markup) =>
    tryGetRichTextSync(markup)!.map((item) => item.text).join();

void main() {
  test('every text of the page is a valid markup', () {
    for (final locale in AppL10n.supportedLocales) {
      for (final line in _lines(greyhoundConfig.about.of(locale))) {
        expect(tryGetRichTextSync(line), isNotNull, reason: line);
      }
    }
  });

  testWidgets('the page shows the text of the app', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: AppL10n.localizationsDelegates,
        supportedLocales: AppL10n.supportedLocales,
        home: AboutScreen(),
      ),
    );

    final about = greyhoundConfig.about.of(const Locale('en'));
    expect(find.text(greyhoundConfig.appName), findsOneWidget);
    expect(find.text(_read(about.sections.first.title)), findsOneWidget);
  });
}
