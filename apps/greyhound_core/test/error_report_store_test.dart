// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/services/error_reports/device_storage_io.dart';
import 'package:greyhound_core/src/services/error_reports/error_report_counts.dart';
import 'package:greyhound_core/src/services/error_reports/error_report_store.dart';

import 'helpers/memory_storage.dart';

ErrorReportStore _store(MemoryStorage storage) => ErrorReportStore(
  settingsKey: 'Test',
  storage: PlatformDeviceStorage(storage: storage),
);

void main() {
  group('ErrorReportStore', () {
    test('starts with no answer and no counts', () {
      final store = _store(MemoryStorage());

      expect(store.readConsent(), ErrorReportConsent.notAsked);
      expect(store.readCounts().attempts, isEmpty);
    });

    test('keeps the consent and the counts under their own keys', () async {
      final storage = MemoryStorage();
      final store = _store(storage);
      await store.writeConsent(ErrorReportConsent.yes);
      await store.writeCounts(
        const ErrorReportCounts(day: '2026-12-30').reserve('a'),
      );

      expect(storage.read('Test.errorReportsConsent'), 'yes');
      expect(storage.read('Test.errorReports'), isNotNull);
      final restored = _store(storage);
      expect(restored.readConsent(), ErrorReportConsent.yes);
      expect(restored.readCounts().sent, {'a'});
    });

    test('reads what it cannot understand as absent', () {
      for (final value in [1, 'maybe', '{', '[]']) {
        final store = _store(
          MemoryStorage({
            'Test.errorReportsConsent': value,
            'Test.errorReports': value,
          }),
        );

        expect(store.readConsent(), ErrorReportConsent.notAsked);
        expect(store.readCounts().sent, isEmpty);
      }
    });
  });
}
