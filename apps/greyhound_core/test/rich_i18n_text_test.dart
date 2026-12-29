// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/widgets/rich_i18n_text.dart';

import 'helpers/localized_app.dart';
import 'helpers/url_launches.dart';

final _theme = ThemeData(colorSchemeSeed: Colors.teal);

Future<void> _pump(WidgetTester tester, String text) => tester.pumpWidget(
  localizedApp(Scaffold(body: RichI18nText(text)), theme: _theme),
);

/// The style of the span that shows [text].
TextStyle? _styleOf(WidgetTester tester, String text) {
  TextStyle? style;
  tester.widget<Text>(find.byType(Text)).textSpan!.visitChildren((span) {
    if (span is TextSpan && span.text == text) {
      style = span.style;
      return false;
    }
    return true;
  });
  return style;
}

void main() {
  group('RichI18nText', () {
    testWidgets('styles the words between the tags', (tester) async {
      await _pump(
        tester,
        '<b>bold</b> <i>italic</i> <u>under</u> '
        "<a href='https://example.com'>link</a> &amp; &lt;",
      );

      expect(find.text('bold italic under link & <'), findsOneWidget);
      expect(_styleOf(tester, 'bold')?.fontWeight, FontWeight.bold);
      expect(_styleOf(tester, 'italic')?.fontStyle, FontStyle.italic);
      expect(_styleOf(tester, 'under')?.decoration, TextDecoration.underline);
      expect(_styleOf(tester, 'link')?.color, _theme.colorScheme.primary);
    });

    testWidgets('leaves colors and sizes to the theme', (tester) async {
      await _pump(tester, '<span color="red" font-size="40">plain</span>');

      expect(_styleOf(tester, 'plain')?.color, isNull);
      expect(_styleOf(tester, 'plain')?.fontSize, isNull);
    });

    testWidgets('a link opens its address outside the app', (tester) async {
      final launches = recordLaunches(tester);
      await _pump(tester, "see <a href='https://example.com/a'>this</a>");

      await tester.tapOnText(find.textRange.ofSubstring('this'));
      expect(launches, ['https://example.com/a']);

      await _pump(tester, "see <a href='https://example.com/b'>that</a>");
      await tester.tapOnText(find.textRange.ofSubstring('that'));
      expect(launches, ['https://example.com/a', 'https://example.com/b']);
    });

    testWidgets('shows a broken markup as it is', (tester) async {
      await _pump(tester, 'a <b>broken & text');

      expect(find.text('a <b>broken & text'), findsOneWidget);
    });
  });
}
