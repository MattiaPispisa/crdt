// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:en_logger/en_logger.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:hive/hive.dart';
import 'package:ninja_greyhound_client/sentry_handler.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry/sentry.dart';

const _box = 'ninja_error_reports';
const _dsn = 'https://key@o1.ingest.example.com/2';

const _vmStack = '''
OperationError: secret
# secret title
#0      openRoom (package:greyhound_core/src/room.dart:12:5)
<asynchronous suspension>
#1      main (file:///home/secret/main.dart:3:1)
''';

const _chromeStack = '''
OperationError: secret
    at openRoom (https://app.example.com/ninja/main.dart.js:12:5)
    at secret
    at https://app.example.com/ninja/main.dart.js:3:1
''';

const _firefoxStack = '''
OperationError: secret
openRoom@https://app.example.com/ninja/main.dart.js:12:5
main@https://app.example.com/ninja/main.dart.js:3:1
''';

void main() {
  late _FakeTransport transport;
  late SentryHandler handler;

  SentryHandler newHandler() => SentryHandler(dsn: _dsn, transport: transport);

  void mockApp({required String buildNumber}) =>
      PackageInfo.setMockInitialValues(
        appName: 'Ninja Greyhound',
        packageName: 'ninja',
        version: '1.2.3',
        buildNumber: buildNumber,
        buildSignature: '',
      );

  setUp(() {
    mockApp(buildNumber: '45');
    transport = _FakeTransport();
    handler = newHandler();
    // The web needs no folder.
    if (kIsWeb) {
      addTearDown(() => Hive.deleteBoxFromDisk(_box));
      return;
    }
    final folder = Directory.systemTemp.createTempSync('ninja_reports');
    Hive.init(folder.path);
    addTearDown(() async {
      await Hive.close();
      folder.deleteSync(recursive: true);
    });
  });

  Future<T> withBox<T>(FutureOr<T> Function(Box<Object?> box) body) async {
    final box = await Hive.openBox<Object?>(_box);
    final result = await body(box);
    await box.close();
    return result;
  }

  /// Gives [log] a logger, and waits for the reports.
  Future<void> logWith(void Function(EnLogger logger) log, {DateTime? at}) =>
      withClock(Clock.fixed(at ?? DateTime.utc(2027, 1, 1, 12)), () async {
        final logger = EnLogger(handlers: [handler]);
        log(logger);
        await logger.close();
      });

  Future<void> logError(
    String message, {
    Object? error,
    String? stack,
    DateTime? at,
  }) => logWith(
    at: at,
    (logger) => logger.error(
      message,
      error: error ?? StateError('secret'),
      stackTrace: stack == null ? null : StackTrace.fromString(stack),
      tags: {'room': 'secret'},
    ),
  );

  Future<Map<String, dynamic>> sentEvent({String? stack}) async {
    await logError('Cannot delete room', stack: stack);
    return transport.events.single;
  }

  Future<List<Object?>> savedValues() => withBox((box) => box.values.toList());

  List<Object?> framesOf(Map<String, dynamic> event) {
    final [thread] = (event['threads'] as Map)['values'] as List;
    return ((thread as Map)['stacktrace'] as Map)['frames'] as List;
  }

  group('sends', () {
    test('an error once a day', () async {
      await logError('a', at: DateTime.utc(2027, 1, 1, 0, 1));
      await logError('a', at: DateTime.utc(2027, 1, 1, 23, 59));
      expect(transport.events, hasLength(1));

      await logError('a', at: DateTime.utc(2027, 1, 2));
      expect(transport.events, hasLength(2));
    });

    test(
      'five errors a day, also from two loggers and after a restart',
      () async {
        await logWith((logger) {
          final scoped = logger.getConfiguredInstance(prefix: 'Room');
          for (final message in ['a', 'b', 'c']) {
            logger.error(message, error: StateError('secret'));
            scoped.error(message, error: StateError('secret'));
          }
        });
        // Closed after each report: another tab must see the next write.
        expect(Hive.isBoxOpen(_box), isFalse);
        handler = newHandler();
        for (final message in ['a', 'd', 'e', 'f']) {
          await logError(message);
        }

        expect(
          [
            for (final event in transport.events)
              (event['message'] as Map)['formatted'],
          ],
          [
            for (final message in ['a', 'b', 'c', 'd', 'e'])
              '$message (StateError)',
          ],
        );
      },
    );

    test('one report for each type and place of the same message', () async {
      await logError('a', stack: _vmStack);
      await logError(
        'a',
        error: const FormatException('secret'),
        stack: _vmStack,
      );
      await logError('a', stack: _chromeStack);
      await logError('a', stack: _chromeStack.replaceAll(':12:5', ':13:5'));

      expect(transport.events, hasLength(4));
    });

    test('one report for an error logged twice', () async {
      final error = StateError('secret');
      await logError('Cannot delete room', error: error);
      await logError('Uncaught error', error: error);

      expect(transport.events, hasLength(1));
    });

    test('no warning', () async {
      await logWith((logger) => logger.warning('a'));

      expect(transport.events, isEmpty);
    });

    test('a report that fails only the next day', () async {
      transport.error = Exception('No network');
      await logError('a');
      transport.error = null;
      await logError('a');
      expect(transport.attempts, 1);

      await logError('a', at: DateTime.utc(2027, 1, 2));
      expect(transport.events, hasLength(1));
    });

    test('nothing when the count cannot be saved', () async {
      // The handler cannot open a box that is open with another type.
      final box = await Hive.openBox<String>(_box);
      await handler.write(
        EnLoggerEntry(
          message: 'a',
          severity: Severity.error,
          timestamp: DateTime.utc(2027),
          eventId: '1',
          tags: const {},
          sequenceNumber: 1,
        ),
      );
      await box.close();

      expect(transport.attempts, 0);
    });
  });

  test('an event holds only the allowed fields', () async {
    final event = await sentEvent(stack: _vmStack);

    Map<String, Object?> frame(
      String function,
      String file,
      int line,
      int col,
    ) => {
      'filename': file.split('/').last,
      'function': function,
      'lineno': line,
      'colno': col,
      'abs_path': endsWith(file),
      'in_app': true,
      'platform': kIsWeb ? 'javascript' : 'dart',
    };
    expect(event, {
      'event_id': isA<String>(),
      'timestamp': isA<String>(),
      'platform': kIsWeb ? 'javascript' : 'other',
      'sdk': {
        'name': kIsWeb ? 'sentry.dart.browser' : 'sentry.dart',
        'version': isA<String>(),
        'packages': [
          {'name': 'pub:sentry', 'version': isA<String>()},
        ],
      },
      'release': 'ninja_greyhound@1.2.3+45',
      'dist': '45',
      'environment': 'production',
      'level': 'error',
      'message': {'formatted': 'Cannot delete room (StateError)'},
      'contexts': {
        'os': {'name': 'Android'},
      },
      'threads': {
        'values': [
          {
            if (!kIsWeb) 'id': isA<int>(),
            if (!kIsWeb) 'name': isA<String>(),
            'crashed': false,
            'current': true,
            'stacktrace': {
              'frames': [
                frame('main', 'main.dart', 3, 1),
                {
                  ...frame(
                    'openRoom',
                    'package:greyhound_core/src/room.dart',
                    12,
                    5,
                  ),
                  'package': 'greyhound_core',
                },
              ],
            },
          },
        ],
      },
    });
    expect(jsonEncode(event), isNot(contains('secret')));
  });

  test('the web app has no build number', () async {
    mockApp(buildNumber: '');
    final event = await sentEvent();

    expect(event['release'], 'ninja_greyhound@1.2.3');
    expect(event, isNot(contains('dist')));
  });

  for (final (browser, stack) in [
    ('Chrome', _chromeStack),
    ('Firefox', _firefoxStack),
  ]) {
    test('the text of the error in a $browser stack trace stays out', () async {
      final event = await sentEvent(stack: stack);

      expect(
        jsonEncode([event, await savedValues()]),
        isNot(contains('secret')),
      );
      expect(
        [
          for (final frame in framesOf(event).cast<Map<String, dynamic>>())
            '${frame['filename']}:${frame['lineno']}:${frame['colno']}',
        ],
        ['main.dart.js:3:1', 'main.dart.js:12:5'],
      );
    });
  }

  test('without known lines there is no stack trace', () async {
    for (final stack in [null, 'OperationError: secret']) {
      transport.events.clear();
      await withBox((box) => box.clear());
      final event = await sentEvent(stack: stack);

      expect(event, isNot(contains('threads')));
      expect(jsonEncode(event), isNot(contains('secret')));
    }
  });

  test('there is a handler only in a release build with a DSN', () {
    final handler = createSentryHandler(isRelease: true, dsn: _dsn);
    expect(handler?.handlerId, errorReportHandlerId);
    expect(createSentryHandler(isRelease: false, dsn: _dsn), isNull);
    expect(createSentryHandler(isRelease: true, dsn: ''), isNull);
  });
}

class _FakeTransport implements Transport {
  final List<Map<String, dynamic>> events = [];

  int attempts = 0;

  /// Thrown by [send] while set.
  Exception? error;

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    attempts++;
    if (error case final error?) {
      throw error;
    }
    final data = await envelope.items.single.dataFactory();
    events.add(jsonDecode(utf8.decode(data)) as Map<String, dynamic>);
    return envelope.header.eventId;
  }
}
