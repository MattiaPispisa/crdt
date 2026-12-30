// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/plugins.dart';
import 'package:en_logger/en_logger.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/services/error_reports/error_report.dart';

const _uuid = '0b8e7f54-3c1d-4a7e-9b1f-2d3c4e5f6a7b';

class _TypeErrorWithValue extends TypeError {
  @override
  String toString() => "TypeError: 'secret' is not a subtype of 'int'";
}

ErrorReport? _tryReport({
  Map<String, dynamic> tags = const {'code': 'room.list'},
  Object? error,
  StackTrace? stackTrace,
}) => ErrorReport.fromEntry(
  EnLoggerEntry(
    message: 'secret message',
    severity: Severity.error,
    timestamp: DateTime.utc(2026),
    eventId: 'event',
    tags: tags,
    sequenceNumber: 0,
    error: error,
    stackTrace: stackTrace,
  ),
);

ErrorReport _report({String? detail, Object? error}) =>
    _tryReport(tags: {'code': 'sync.data', 'detail': ?detail}, error: error)!;

ErrorReport _uncaught(String stack, {Object? error}) => _tryReport(
  tags: const {'code': ErrorReport.uncaughtCode},
  error: error,
  stackTrace: StackTrace.fromString(stack),
)!;

void main() {
  group('ErrorReport', () {
    test('needs a code', () {
      expect(_tryReport(tags: const {}), isNull);
      expect(_tryReport(tags: const {'code': ''}), isNull);
      expect(_tryReport()?.code, 'room.list');
    });

    test('leaves out the text of an error that can hold user data', () {
      final errors = {
        'FormatException': const FormatException('secret', 'secret'),
        'ErrorMessage': const ErrorMessage(
          code: 'secret',
          message: 'secret',
          documentId: 'secret',
        ),
        'TypeError': _TypeErrorWithValue(),
        'ArgumentError': ArgumentError.value('secret'),
      };
      for (final MapEntry(key: type, value: error) in errors.entries) {
        final report = _report(detail: 'our text', error: error);

        expect(report.type, type);
        expect(report.detail, 'our text');
        expect(report.key, isNot(contains('secret')));
        expect(_report(error: error).detail, isNull);
      }
    });

    test('adds the text of a harmless error after the detail', () {
      final errors = {
        'StateError': StateError('cause'),
        'RangeError': RangeError('cause'),
        'UnsupportedError': UnsupportedError('cause'),
        'CrdtException': const CrdtException('cause'),
        'FragmentReassemblyException': const FragmentReassemblyException(
          1,
          'cause',
        ),
      };
      for (final MapEntry(key: type, value: error) in errors.entries) {
        final report = _report(detail: 'our text', error: error);

        expect(report.type, type);
        expect(report.detail, 'our text: $error');
      }
    });

    test('replaces the ids in the detail', () {
      final details = {
        'peer $_uuid left': 'peer <id> left',
        'change $_uuid@1767052800000.3 is late': 'change <id> is late',
        'key 0123456789abcdef0 is wrong': 'key <id> is wrong',
        'room my-secret-room needs a key': 'room <id> needs a key',
        'Document: my-secret-room is closed': 'Document: <id> is closed',
        'the history of my-secret-room is short':
            'the history of <id> is short',
      };
      for (final MapEntry(key: text, value: clean) in details.entries) {
        expect(_report(detail: text).detail, clean);
        expect(_report(error: StateError(text)).detail, 'Bad state: $clean');
      }
    });

    test('cuts a long detail', () {
      expect(_report(detail: 'a b ' * 100).detail, hasLength(300));
    });

    test('groups two details that differ by ids and numbers', () {
      final first = _report(detail: 'peer $_uuid sent 9 bytes');
      final second = _report(
        detail: 'peer ${_uuid.replaceFirst('0', '1')} sent 1024 bytes',
      );

      expect(second.key, first.key);
      expect(second.fingerprint, first.fingerprint);
    });

    test('tells two different details apart', () {
      final first = _report(detail: 'unknown message');
      final second = _report(detail: 'message too large');

      expect(second.key, isNot(first.key));
      expect(second.fingerprint, isNot(first.fingerprint));
    });

    test('identifies an uncaught error by the first line of our code', () {
      const sdkLines =
          '#0      List.first (dart:core-patch/growable_array.dart:344:5)\n'
          '#1      State.build (package:flutter/src/widgets/framework.dart:9:3)';
      final first = _uncaught(
        '$sdkLines\n#2      open (package:greyhound_core/src/room.dart:12:7)',
      );
      final second = _uncaught(
        '$sdkLines\n#2      close (package:greyhound_core/src/room.dart:40:7)',
      );

      expect(first.key, contains('package:greyhound_core/src/room.dart:12:7'));
      expect(first.key, isNot(contains('framework.dart')));
      expect(second.key, isNot(first.key));
      expect(first.fingerprint, isNull);
    });

    test('identifies an uncaught web error by its first five lines', () {
      const lines = [
        '    at Object.a (https://example.com/main.dart.js:1:10)',
        '    at b (https://example.com/main.dart.js:2:20)',
        'c@https://example.com/main.dart.js:3:30',
        'https://example.com/main.dart.js:4:40',
        '    at https://example.com/main.dart.js:5:50',
      ];
      String stack(String header, String last) =>
          [header, ...lines, last].join('\n');
      final report = _uncaught(
        stack('TypeError: secret', '    at f (main.dart.js:6:60)'),
      );

      for (final place in ['1:10', '2:20', '3:30', '4:40', '5:50']) {
        expect(report.key, contains('main.dart.js:$place'));
      }
      expect(report.key, isNot(contains('6:60')));
      expect(report.key, isNot(contains('secret')));
      expect(_uncaught(stack('TypeError: other', '')).key, report.key);
    });

    test('keeps a stack trace that is only a header out of the key', () {
      expect(_uncaught('TypeError: secret').key, isNot(contains('secret')));
    });
  });
}
