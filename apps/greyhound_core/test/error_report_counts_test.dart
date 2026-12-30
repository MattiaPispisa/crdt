// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/services/error_reports/error_report_counts.dart';

void main() {
  group('ErrorReportCounts', () {
    test('starts again on another day', () {
      final counts = const ErrorReportCounts(day: '2026-12-30').reserve('a');

      expect(counts.forDay('2026-12-30').canSend('a'), isFalse);
      expect(counts.forDay('2026-12-31').canSend('a'), isTrue);
    });

    test('keeps its values in JSON', () {
      final counts = const ErrorReportCounts(
        day: '2026-12-30',
      ).reserve('a').release('a').reserve('b');
      final restored = ErrorReportCounts.fromJson(counts.toJson());

      expect(restored.day, '2026-12-30');
      expect(restored.sent, {'b'});
      expect(restored.attempts, {'a': 1, 'b': 1});
    });

    test('reads a payload it does not recognize as no counts', () {
      const payloads = <Map<Object?, Object?>>[
        {},
        {'day': 1, 'sent': <String>[], 'attempts': <String, int>{}},
        {'day': '2026-12-30', 'sent': 'a', 'attempts': <String, int>{}},
        {
          'day': '2026-12-30',
          'sent': [1],
          'attempts': <String, int>{},
        },
        {
          'day': '2026-12-30',
          'sent': <String>[],
          'attempts': {'a': 'b'},
        },
      ];
      for (final payload in payloads) {
        final counts = ErrorReportCounts.fromJson(payload);

        expect(counts.day, isEmpty);
        expect(counts.sent, isEmpty);
        expect(counts.attempts, isEmpty);
      }
    });
  });
}
