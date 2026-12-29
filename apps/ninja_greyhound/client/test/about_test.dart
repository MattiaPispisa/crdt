// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:ninja_greyhound_client/config.dart';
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
      for (final line in _lines(ninjaConfig.about.of(locale))) {
        expect(tryGetRichTextSync(line), isNotNull, reason: line);
      }
    }
  });

  test('the page says what the store says, in every language of it', () {
    final folders = Directory('store/google_play').listSync()
      ..sort((a, b) => a.path.compareTo(b.path));
    final languages = <String>[];
    for (final folder in folders.whereType<Directory>()) {
      final language = folder.uri.pathSegments
          .lastWhere((segment) => segment.isNotEmpty)
          .split('-')
          .first;
      languages.add(language);
      final about = ninjaConfig.about.of(Locale(language));
      final blocks = [
        ...about.intro.map(_read),
        for (final section in about.sections)
          [
            _read(section.title),
            for (final point in section.points) '• ${_read(point)}',
          ].join('\n'),
        _read(about.closing),
      ];

      expect(
        '${blocks.join('\n\n')}\n',
        File('${folder.path}/full_description.txt').readAsStringSync(),
        reason: folder.path,
      );
    }

    expect(
      languages,
      unorderedEquals([
        for (final locale in AppL10n.supportedLocales) locale.languageCode,
      ]),
    );
  });

  for (final language in [
    'de-DE',
    'en-US',
    'es-ES',
    'fr-FR',
    'it-IT',
    'pt-BR',
  ]) {
    test('the store texts in $language respect the limits of Google Play', () {
      String read(String name) =>
          File('store/google_play/$language/$name.txt').readAsStringSync();

      expect(read('title'), ninjaConfig.appName);
      for (final (name, limit) in [
        ('title', 30),
        ('short_description', 80),
        ('full_description', 4000),
      ]) {
        expect(
          read(name).runes.length,
          inInclusiveRange(1, limit),
          reason: name,
        );
      }
      expect(read('short_description'), isNot(endsWith('\n')));
    });
  }

  test('the words on tracking link the privacy policy', () {
    for (final locale in AppL10n.supportedLocales) {
      final links = [
        for (final line in _lines(ninjaConfig.about.of(locale)))
          for (final item in tryGetRichTextSync(line)!) ?item.link,
      ];

      expect(links, [ninjaConfig.privacyUrl], reason: locale.languageCode);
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

    final about = ninjaConfig.about.of(const Locale('en'));
    expect(find.text(ninjaConfig.appName), findsOneWidget);
    expect(find.text(_read(about.sections.first.title)), findsOneWidget);
  });
}
