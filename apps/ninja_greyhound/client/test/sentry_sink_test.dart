// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ninja_greyhound_client/sentry_sink.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry/sentry.dart';

import 'helpers/request_body_web.dart'
    if (dart.library.io) 'helpers/request_body_io.dart';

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
  late List<List<Map<String, dynamic>>> envelopes;
  late http.Client client;
  late SentrySink sink;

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
    envelopes = [];
    client = MockClient((request) async {
      final lines = [
        for (final line in const LineSplitter().convert(requestBody(request)))
          jsonDecode(line) as Map<String, dynamic>,
      ];
      envelopes.add(lines);
      return http.Response(jsonEncode({'id': lines.first['event_id']}), 200);
    });
    sink = SentrySink(dsn: _dsn, httpClient: client);
    addTearDown(() => sink.close());
  });

  Future<Map<String, dynamic>> sentEvent(ErrorReport report) async {
    await sink.open();
    expect(await sink.send(report), isTrue);
    return envelopes.single.last;
  }

  test('nothing is sent before open and after close', () async {
    expect(await sink.send(const _Report()), isFalse);
    expect(envelopes, isEmpty);

    await sink.open();
    expect(await sink.send(const _Report()), isTrue);
    expect(envelopes, hasLength(1));

    await sink.close();
    expect(await sink.send(const _Report()), isFalse);
    expect(envelopes, hasLength(1));

    await sink.open();
    expect(await sink.send(const _Report()), isTrue);
    expect(envelopes, hasLength(2));
  });

  test('an event holds only the allowed fields', () async {
    final event = await sentEvent(
      _Report(
        detail: 'Room not saved',
        stackTrace: StackTrace.fromString(_vmStack),
        fingerprint: const ['room.storage', 'StateError', 'Room not saved'],
      ),
    );

    final sdk = {
      'name': kIsWeb ? 'sentry.dart.browser' : 'sentry.dart',
      'version': isA<String>(),
    };
    expect(event, {
      'event_id': isA<String>(),
      'timestamp': isA<String>(),
      'platform': kIsWeb ? 'javascript' : 'other',
      'sdk': sdk,
      'release': 'ninja_greyhound@1.2.3+45',
      'dist': '45',
      'environment': 'production',
      'level': 'error',
      'tags': {'code': 'room.storage'},
      'fingerprint': ['room.storage', 'StateError', 'Room not saved'],
      if (kIsWeb)
        'request': {
          'headers': {'User-Agent': contains('Mozilla')},
        }
      else
        'contexts': {
          'os': {'name': isA<String>()},
        },
      'exception': {
        'values': [
          {
            'type': 'StateError',
            'value': 'room.storage: Room not saved',
            'stacktrace': {
              'frames': [
                {
                  'filename': 'main.dart',
                  'function': 'main',
                  'lineno': 3,
                  'colno': 1,
                  if (!kIsWeb) 'abs_path': 'main.dart',
                  'in_app': true,
                  'platform': kIsWeb ? 'javascript' : 'dart',
                },
                {'abs_path': '<asynchronous suspension>'},
                {
                  'filename': 'room.dart',
                  'package': 'greyhound_core',
                  'function': 'openRoom',
                  'lineno': 12,
                  'colno': 5,
                  if (!kIsWeb)
                    'abs_path': 'package:greyhound_core/src/room.dart',
                  'in_app': true,
                  'platform': kIsWeb ? 'javascript' : 'dart',
                },
              ],
            },
          },
        ],
      },
    });
    expect(envelopes.single, [
      {'event_id': event['event_id'], 'sdk': sdk, 'sent_at': isA<String>()},
      {
        'type': 'event',
        'content_type': 'application/json',
        'length': isA<int>(),
      },
      event,
    ]);
  });

  test('a report without a stack trace has no stack trace, '
      'and Sentry groups one without a fingerprint', () async {
    mockApp(buildNumber: '');

    final event = await sentEvent(const _Report());

    expect(event['exception'], {
      'values': [
        {'type': 'StateError', 'value': 'room.storage'},
      ],
    });
    expect(event, isNot(contains('fingerprint')));
    expect(event, isNot(contains('threads')));
    expect(event, isNot(contains('dist')));
    expect(event['release'], 'ninja_greyhound@1.2.3');
  });

  for (final (browser, stack) in [
    ('Chrome', _chromeStack),
    ('Firefox', _firefoxStack),
  ]) {
    test('the text of the error in a $browser stack trace stays out', () async {
      final event = await sentEvent(
        _Report(stackTrace: StackTrace.fromString(stack)),
      );

      expect(jsonEncode(event), isNot(contains('secret')));
      expect(jsonEncode(event), isNot(contains('app.example.com')));
      final exceptions = (event['exception'] as Map)['values'] as List;
      final trace = (exceptions.single as Map)['stacktrace'] as Map;
      expect(
        [
          for (final frame in trace['frames'] as List)
            if (frame case {
              'filename': final Object? file,
              'lineno': final Object? line,
              'colno': final Object? column,
            })
              '$file:$line:$column'
            else
              frame,
        ],
        ['main.dart.js:3:1', 'main.dart.js:12:5'],
      );
    });
  }

  test('a stack trace of unknown lines is not sent', () async {
    final event = await sentEvent(
      _Report(stackTrace: StackTrace.fromString('OperationError: secret')),
    );

    expect(jsonEncode(event), isNot(contains('secret')));
    expect(jsonEncode(event), isNot(contains('stacktrace')));
  });

  test('a report that does not arrive is not sent', () async {
    sink = SentrySink(
      dsn: _dsn,
      httpClient: MockClient(
        (_) async => throw http.ClientException('No network'),
      ),
    );
    await sink.open();

    expect(await sink.send(const _Report()), isFalse);
  });

  test('an event of someone else is dropped', () async {
    await sink.open();

    await Sentry.captureException(StateError('secret'));
    await Sentry.captureMessage('secret');

    expect(envelopes, isEmpty);
  });

  test('there is a sink only in a release build with a DSN', () {
    expect(createSentrySink(isRelease: true, dsn: _dsn), isA<SentrySink>());
    expect(createSentrySink(isRelease: false, dsn: _dsn), isNull);
    expect(createSentrySink(isRelease: true, dsn: ''), isNull);
  });
}

class _Report implements ErrorReport {
  const _Report({this.detail, this.stackTrace, this.fingerprint});

  @override
  String get code => 'room.storage';

  @override
  String get type => 'StateError';

  @override
  String get key => 'key';

  @override
  final String? detail;

  @override
  final StackTrace? stackTrace;

  @override
  final List<String>? fingerprint;
}
