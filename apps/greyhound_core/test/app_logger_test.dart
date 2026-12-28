// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';

/// What a logger prints after an error, a warning and an info, each from the
/// logger itself or from one of its instances.
Future<List<String>> _printed({required bool release}) async {
  final lines = <String>[];
  final logger = createAppLogger(
    release: release,
    printLog: (line) => lines.add('$line'),
  );
  final sync = logger.getConfiguredInstance(prefix: 'Sync');
  for (final (name, log) in [('root', logger), ('sync', sync)]) {
    log
      ..error(
        '$name error',
        error: StateError('$name cause'),
        stackTrace: StackTrace.fromString('$name trace'),
      )
      ..warning('$name warning')
      ..info('$name info');
  }
  // Waits for the pending writes.
  await logger.close();
  await sync.close();
  return lines;
}

void main() {
  group('createAppLogger', () {
    test('prints errors and warnings in a release build', () async {
      final lines = (await _printed(release: true)).join('\n');

      for (final name in ['root', 'sync']) {
        expect(lines, contains('$name error'));
        expect(lines, contains('$name cause'));
        expect(lines, contains('$name trace'));
        expect(lines, contains('$name warning'));
        expect(lines, isNot(contains('$name info')));
      }
      // No colors: a browser console would show the escape codes.
      expect(lines, isNot(contains('\x1B')));
    });

    test('prints nothing in a debug build', () async {
      expect(await _printed(release: false), isEmpty);
    });
  });
}
