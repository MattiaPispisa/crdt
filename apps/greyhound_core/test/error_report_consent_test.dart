// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/l10n/gen/app_l10n.dart';
import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/services/error_reports/device_storage_io.dart';
import 'package:greyhound_core/src/services/error_reports/error_report_store.dart';
import 'package:greyhound_core/src/widgets/error_report_consent.dart';

import 'helpers/localized_app.dart';
import 'helpers/memory_storage.dart';
import 'helpers/url_launches.dart';

const _privacyUrl = 'https://example.com/privacy';

Future<ErrorReportConsentCubit> _pump(
  WidgetTester tester, {
  required Widget child,
  MemoryStorage? storage,
  Locale locale = const Locale('en'),
}) async {
  final cubit = ErrorReportConsentCubit(
    store: ErrorReportStore(
      settingsKey: 'Test',
      storage: PlatformDeviceStorage(storage: storage ?? MemoryStorage()),
    ),
    onRefused: () async {},
  );
  addTearDown(cubit.close);
  await tester.pumpWidget(
    BlocProvider.value(
      value: cubit,
      child: localizedApp(
        Scaffold(body: SingleChildScrollView(child: child)),
        locale: locale,
      ),
    ),
  );
  return cubit;
}

void main() {
  group('ErrorReportConsentCard', () {
    testWidgets('opens the privacy policy', (tester) async {
      final launches = recordLaunches(tester);
      await _pump(
        tester,
        child: const ErrorReportConsentCard(privacyUrl: _privacyUrl),
      );

      await tester.tap(find.text('Privacy policy'));
      await tester.pumpAndSettle();

      expect(launches, [_privacyUrl]);
      expect(find.text('Help fix problems?'), findsOneWidget);
    });

    testWidgets('gives both answers the same weight', (tester) async {
      await _pump(
        tester,
        child: const ErrorReportConsentCard(privacyUrl: null),
      );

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
        await _pump(
          tester,
          child: const ErrorReportConsentCard(privacyUrl: _privacyUrl),
          locale: locale,
        );
        await tester.pump();

        expect(tester.takeException(), isNull, reason: '$locale');
        expect(find.byType(OutlinedButton), findsNWidgets(2));
      }
    });

    testWidgets('stays when the answer cannot be saved', (tester) async {
      final cubit = await _pump(
        tester,
        child: const ErrorReportConsentCard(privacyUrl: _privacyUrl),
        storage: _FullStorage(),
      );

      await tester.tap(find.text('No, thanks'));
      await tester.pumpAndSettle();

      expect(cubit.state, ErrorReportConsent.notAsked);
      expect(find.text('Help fix problems?'), findsOneWidget);
    });
  });

  testWidgets(
    'ErrorReportConsentSwitch stays when the choice cannot be saved',
    (tester) async {
      await _pump(
        tester,
        child: const ErrorReportConsentSwitch(),
        storage: _FullStorage({'Test.errorReportsConsent': 'yes'}),
      );

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    },
  );
}

class _FullStorage extends MemoryStorage {
  _FullStorage([super.seed]);

  @override
  Future<void> write(String key, dynamic value) async =>
      throw StateError('no space');
}
