// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:en_logger/en_logger.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/services/error_reports/device_storage.dart';
import 'package:greyhound_core/src/services/error_reports/error_report_store.dart';
import 'package:greyhound_core/src/services/error_reports/error_reporter.dart';

import 'helpers/recording_report_sink.dart';

class _MemoryDeviceStorage implements DeviceStorage {
  final Map<String, String> _values = {};
  bool failsToWrite = false;

  @override
  String? read(String key) => _values[key];

  @override
  Future<void> write(String key, String value) async {
    if (failsToWrite) {
      throw StateError('storage full');
    }
    // A write that is not awaited is not visible yet.
    await Future<void>.delayed(Duration.zero);
    _values[key] = value;
  }
}

class _App {
  _App(this.storage, {bool started = true}) {
    if (started) {
      reporter.start(store);
    }
  }

  final _MemoryDeviceStorage storage;
  final RecordingReportSink sink = RecordingReportSink();
  final List<Object> loggerErrors = [];

  late final ErrorReportStore store = ErrorReportStore(
    settingsKey: 'Test',
    storage: storage,
  );
  late final ErrorReporter reporter = ErrorReporter(sink: sink);
  late final EnLogger logger = EnLogger(
    onError: (error, _, _) => loggerErrors.add(error),
  )..addHandler(reporter);

  Future<void> log(String? code, {Object? error}) {
    logger.error('message', error: error, tags: {'code': ?code});
    return pumpEventQueue();
  }
}

void main() {
  late _MemoryDeviceStorage storage;

  setUp(() => storage = _MemoryDeviceStorage());

  Future<_App> appWithConsent() async {
    final app = _App(storage);
    await app.store.writeConsent(ErrorReportConsent.yes);
    return app;
  }

  group('ErrorReporter', () {
    test('sends an error with a code', () async {
      final app = await appWithConsent();
      await app.log('a');
      await app.log('b');

      expect(app.sink.calls, ['open', 'send a', 'send b']);
    });

    test('ignores a log without a code or below error', () async {
      final app = await appWithConsent();
      await app.log(null);
      app.logger.warning('message', tags: {'code': 'a'});
      await pumpEventQueue();

      expect(app.sink.calls, isEmpty);
    });

    test('sends nothing before it is started', () async {
      final app = _App(storage, started: false);
      await app.store.writeConsent(ErrorReportConsent.yes);
      await app.log('a');
      expect(app.sink.calls, isEmpty);

      app.reporter.start(app.store);
      await app.log('a');
      expect(app.sink.calls, ['open', 'send a']);
    });

    test('never calls the sink without consent', () async {
      final app = _App(storage);
      await app.log('a');
      await app.store.writeConsent(ErrorReportConsent.no);
      await app.log('b');

      expect(app.sink.calls, isEmpty);
    });

    test('sends the same error once a day', () async {
      final app = await appWithConsent();
      await withClock(Clock.fixed(DateTime.utc(2026, 12, 30, 23)), () async {
        await app.log('a');
        await app.log('a');
      });
      expect(app.sink.reports, hasLength(1));

      await withClock(
        Clock.fixed(DateTime.utc(2026, 12, 31, 1)),
        () => app.log('a'),
      );
      expect(app.sink.reports, hasLength(2));
    });

    test('sends five errors a day', () async {
      final app = await appWithConsent();
      for (final code in ['a', 'b', 'c', 'd', 'e', 'f']) {
        await app.log(code);
      }

      expect(
        [for (final report in app.sink.reports) report.code],
        ['a', 'b', 'c', 'd', 'e'],
      );
    });

    test('tries an error that did not arrive three times', () async {
      final app = await appWithConsent();
      app.sink.onSend = () => false;
      for (var i = 0; i < 4; i++) {
        await app.log('a');
      }

      expect(app.sink.reports, hasLength(3));
    });

    test('tries fifteen times a day', () async {
      final app = await appWithConsent();
      app.sink.onSend = () => false;
      for (var i = 0; i < 16; i++) {
        await app.log('code$i');
      }

      expect(app.sink.reports, hasLength(15));
    });

    test('counts a report that is still on its way', () async {
      final app = await appWithConsent();
      final sending = Completer<bool>();
      app.sink.onSend = () => sending.future;
      await app.log('a');
      await app.log('a');
      expect(app.sink.reports, hasLength(1));

      for (final code in ['b', 'c', 'd', 'e', 'f']) {
        await app.log(code);
      }
      expect(app.sink.reports, hasLength(5));

      sending.complete(false);
      await pumpEventQueue();
      await app.log('a');
      expect(app.sink.reports, hasLength(6));
    });

    test('a report that fails after midnight leaves the new day as it '
        'is', () async {
      final app = await appWithConsent();
      final sending = Completer<bool>();
      app.sink.onSend = () => sending.future;
      await withClock(
        Clock.fixed(DateTime.utc(2026, 12, 30)),
        () => app.log('a'),
      );
      app.sink.onSend = () => true;
      await withClock(Clock.fixed(DateTime.utc(2026, 12, 31)), () async {
        await app.log('a');
        sending.complete(false);
        await pumpEventQueue();
        await app.log('a');
      });

      expect(app.sink.reports, hasLength(2));
    });

    test('sends an error logged twice in a row once', () async {
      final app = await appWithConsent();
      final error = StateError('cause');
      await app.log('a', error: error);
      await app.log('b', error: error);
      expect(app.sink.calls, ['open', 'send a']);

      await app.log('c', error: StateError('cause'));
      expect(app.sink.calls.last, 'send c');
    });

    test('ignores an error logged again after it was not sent', () async {
      final app = await appWithConsent();
      final error = StateError('cause');
      await app.log(null, error: error);
      await app.log('a', error: error);

      expect(app.sink.calls, isEmpty);
    });

    test('keeps the counts after a restart', () async {
      final app = await appWithConsent();
      await app.log('a');

      final restarted = _App(storage);
      await restarted.log('a');
      await restarted.log('b');
      expect(restarted.sink.calls, ['open', 'send b']);
    });

    test('shares limits and consent with another tab', () async {
      final first = await appWithConsent();
      final second = _App(storage);
      await first.log('a');
      await second.log('a');
      expect(second.sink.calls, isEmpty);

      await second.store.writeConsent(ErrorReportConsent.no);
      await first.log('b');
      expect(first.sink.calls, ['open', 'send a', 'close']);
    });

    test('opens and closes the sink in order', () async {
      final app = await appWithConsent();
      final opening = Completer<void>();
      app.sink.onOpen = () => opening.future;
      await app.log('a');
      await app.store.writeConsent(ErrorReportConsent.no);
      await app.log('b');
      await app.store.writeConsent(ErrorReportConsent.yes);
      await app.log('c');
      expect(app.sink.calls, isEmpty);

      opening.complete();
      await pumpEventQueue();
      expect(app.sink.calls, ['open', 'send a', 'close', 'open', 'send c']);
    });

    test('sends nothing when the consent ends while the sink opens', () async {
      final app = await appWithConsent();
      final opening = Completer<void>();
      app.sink.onOpen = () => opening.future;
      await app.log('a');
      await app.store.writeConsent(ErrorReportConsent.no);
      opening.complete();
      await pumpEventQueue();

      expect(app.sink.calls, ['open', 'close']);
    });

    test('closes an open sink when asked, after it opened', () async {
      final app = await appWithConsent();
      await app.reporter.closeSink();
      expect(app.sink.calls, isEmpty);

      final opening = Completer<void>();
      app.sink.onOpen = () => opening.future;
      await app.log('a');
      final closing = app.reporter.closeSink();
      expect(app.sink.calls, isEmpty);

      opening.complete();
      await closing;
      expect(app.sink.calls, ['open', 'send a', 'close']);
    });

    test('keeps an error of the sink to itself', () async {
      final app = await appWithConsent();
      Never fail() => throw StateError('no network');
      app.sink.onOpen = fail;
      await app.log('a');
      expect(app.sink.calls, isEmpty);

      app.sink
        ..onOpen = () {}
        ..onSend = fail
        ..onClose = fail;
      await app.log('a');
      app.sink.onSend = () => true;
      await app.log('a');
      expect(app.sink.calls, ['open', 'send a', 'send a']);

      await app.store.writeConsent(ErrorReportConsent.no);
      await app.log('b');
      expect(app.loggerErrors, isEmpty);
    });

    test('sends nothing when it cannot save the counts', () async {
      final app = await appWithConsent();
      storage.failsToWrite = true;
      await app.log('a');

      expect(app.sink.calls, isEmpty);
      expect(app.loggerErrors, isEmpty);
    });
  });
}
