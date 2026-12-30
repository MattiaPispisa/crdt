// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/l10n/gen/app_l10n.dart';
import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/widgets/error_report_consent.dart';

import 'helpers/localized_app.dart';
import 'helpers/memory_storage.dart';
import 'helpers/test_config.dart';
import 'helpers/url_launches.dart';

const _privacyUrl = 'https://example.com/privacy';

Future<void> _pump(
  WidgetTester tester, {
  required String? privacyUrl,
  Locale locale = const Locale('en'),
}) => tester.pumpWidget(
  BlocProvider(
    create: (_) =>
        UserSettingsCubit(config: testConfig, storage: MemoryStorage()),
    child: localizedApp(
      Scaffold(
        body: SingleChildScrollView(
          child: ErrorReportConsentCard(privacyUrl: privacyUrl),
        ),
      ),
      locale: locale,
    ),
  ),
);

void main() {
  group('ErrorReportConsentCard', () {
    testWidgets('opens the privacy policy', (tester) async {
      final launches = recordLaunches(tester);
      await _pump(tester, privacyUrl: _privacyUrl);

      await tester.tap(find.text('Privacy policy'));
      await tester.pumpAndSettle();

      expect(launches, [_privacyUrl]);
      expect(find.text('Help fix problems?'), findsOneWidget);
    });

    testWidgets('gives both answers the same weight', (tester) async {
      await _pump(tester, privacyUrl: null);

      final [accept, refuse] = [
        for (final label in ['Send reports', 'No, thanks'])
          tester.widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, label),
          ),
      ];
      expect(accept.style, refuse.style);
      expect(find.text('Privacy policy'), findsNothing);
    });

    testWidgets('fits a phone with large text in every language', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(312, 640)
        ..devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);

      for (final locale in AppL10n.supportedLocales) {
        await _pump(tester, privacyUrl: _privacyUrl, locale: locale);
        await tester.pump();

        expect(tester.takeException(), isNull, reason: '$locale');
        expect(find.byType(OutlinedButton), findsNWidgets(2));
      }
    });
  });
}
