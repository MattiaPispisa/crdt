// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/screens/about_screen.dart';

import 'helpers/localized_app.dart';
import 'helpers/router_app.dart';
import 'helpers/test_config.dart';
import 'helpers/url_launches.dart';

/// Whether [text] is announced as a title.
bool _isHeader(String text) => find
    .ancestor(
      of: find.text(text),
      matching: find.byWidgetPredicate(
        (widget) => widget is Semantics && (widget.properties.header ?? false),
      ),
    )
    .evaluate()
    .isNotEmpty;

void main() {
  group('AboutScreen', () {
    testWidgets('opens from Home, and the arrow goes back', (tester) async {
      final router = await pumpRouterApp(tester);

      final button = find.widgetWithText(
        TextButton,
        'What is Greyhound Markdown?',
      );
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(locationOf(router), '/about');
      expect(find.byType(AboutScreen), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Greyhound Markdown'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(locationOf(router), '/');
    });

    testWidgets('shows the text of the app in the chosen language', (
      tester,
    ) async {
      await useOtherConfig();
      for (final (locale, shown, hidden) in [
        (
          const Locale('en'),
          [
            'First paragraph.',
            'Second paragraph.',
            'Privacy',
            'No account',
            'No tracking',
            'Last line.',
          ],
          'Riservatezza',
        ),
        (
          const Locale('it'),
          [
            'Primo paragrafo.',
            'Riservatezza',
            'Nessun account',
            'Ultima riga.',
          ],
          'Privacy',
        ),
      ]) {
        await tester.pumpWidget(
          localizedApp(const AboutScreen(), locale: locale),
        );
        await tester.pumpAndSettle();

        for (final text in shown) {
          expect(find.text(text), findsOneWidget, reason: text);
        }
        expect(find.text(hidden), findsNothing);
        expect(_isHeader(shown[locale.languageCode == 'en' ? 2 : 1]), isTrue);
        expect(find.text('•'), findsWidgets);
      }
    });

    testWidgets('a link of the text opens its address', (tester) async {
      await useOtherConfig();
      final launches = recordLaunches(tester);
      await tester.pumpWidget(localizedApp(const AboutScreen()));

      await tester.tapOnText(find.textRange.ofSubstring('tracking'));

      expect(launches, ['https://example.com/privacy']);
    });
  });
}
