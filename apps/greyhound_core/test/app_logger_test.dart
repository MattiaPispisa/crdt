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

/// What the developer console and the browser console get from an uncaught
/// error, then from an error of the app.
Future<({List<String> developer, List<String> printed})> _uncaught({
  required bool release,
}) async {
  final developer = <String>[];
  final printed = <String>[];
  final logger = createAppLogger(
    release: release,
    printLog: (line) => printed.add('$line'),
    developerLog:
        (
          message, {
          time,
          sequenceNumber,
          level = 0,
          name = '',
          zone,
          error,
          stackTrace,
        }) => developer.add(message),
  );
  for (final scope in [LogScope.uncaught, LogScope.app]) {
    final scoped = logger.getConfiguredInstance(prefix: scope.prefix)
      ..error('${scope.name} error');
    await scoped.close();
  }
  await logger.close();
  return (developer: developer, printed: printed);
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

    test('leaves an uncaught error to Flutter in a debug build', () async {
      final console = await _uncaught(release: false);

      expect(console.developer.single, contains('app error'));
      expect(console.printed, isEmpty);
    });

    test('prints an uncaught error once in a release build', () async {
      final console = await _uncaught(release: true);

      expect(
        console.printed.where((line) => line.contains('uncaught error')),
        hasLength(1),
      );
    });
  });
}
