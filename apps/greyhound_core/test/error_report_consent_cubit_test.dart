// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/greyhound_core.dart';
import 'package:greyhound_core/src/services/error_reports/device_storage_io.dart';
import 'package:greyhound_core/src/services/error_reports/error_report_store.dart';

import 'helpers/memory_storage.dart';

void main() {
  late MemoryStorage storage;
  late int refusals;

  setUp(() {
    storage = MemoryStorage();
    refusals = 0;
  });

  ErrorReportConsentCubit cubit() {
    final cubit = ErrorReportConsentCubit(
      store: ErrorReportStore(
        settingsKey: 'Test',
        storage: PlatformDeviceStorage(storage: storage),
      ),
      onRefused: () async => refusals++,
    );
    addTearDown(cubit.close);
    return cubit;
  }

  group('ErrorReportConsentCubit', () {
    test('has not asked on a first visit', () {
      expect(cubit().state, ErrorReportConsent.notAsked);
    });

    test('saves the choice under its own key only', () async {
      final consent = cubit();
      await consent.choose(accepted: true);

      expect(consent.state, ErrorReportConsent.yes);
      expect(storage.read('Test.errorReportsConsent'), 'yes');
      expect(storage.read('Test.errorReports'), isNull);
      expect(storage.read('Test'), isNull);
      expect(cubit().state, ErrorReportConsent.yes);
      expect(refusals, 0);

      await consent.choose(accepted: false);
      expect(consent.state, ErrorReportConsent.no);
      expect(storage.read('Test.errorReportsConsent'), 'no');
      expect(refusals, 1);
    });

    testWidgets('shows the choice of another tab when the app shows again', (
      tester,
    ) async {
      final first = cubit()..watchVisibility();
      final second = cubit()..watchVisibility();
      await first.choose(accepted: true);
      expect(second.state, ErrorReportConsent.notAsked);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();

      expect(second.state, first.state);
    });
  });
}
