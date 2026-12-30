// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:en_logger/en_logger.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';
import 'package:greyhound_core/src/services/error_reports/device_storage_io.dart';
import 'package:greyhound_core/src/services/error_reports/error_report_store.dart';
import 'package:greyhound_core/src/services/error_reports/error_reporter.dart';

import 'helpers/memory_storage.dart';
import 'helpers/recording_report_sink.dart';
import 'helpers/test_config.dart';

/// Keeps the prefix and severity of every log it receives.
class _RecordingHandler extends EnLoggerHandler {
  final List<({String? prefix, Severity severity, String message})> logs = [];

  @override
  void write(EnLoggerEntry entry) {
    logs.add((
      prefix: entry.prefix,
      severity: entry.severity,
      message: entry.message,
    ));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('each scope logs through its own prefixed instance', () async {
    // Before the first `loggerFor`: an instance copies the root's handlers
    // when it is created.
    final handler = _RecordingHandler();
    getIt<EnLogger>().addHandler(handler);

    for (final scope in LogScope.values) {
      loggerFor(scope).info('hello');
    }
    await pumpEventQueue();

    expect(handler.logs.map((log) => log.prefix), [
      for (final scope in LogScope.values) scope.prefix,
    ]);
    expect(
      handler.logs.map((log) => log.severity),
      everyElement(Severity.informational),
    );
    expect(loggerFor(LogScope.room), same(loggerFor(LogScope.room)));
  });

  test('provides the router', () {
    expect(getIt<GoRouter>(), same(getIt<GoRouter>()));
  });

  test('has no error reporter without a sink', () {
    expect(getIt.isRegistered<ErrorReporter>(), isFalse);
  });

  test('with a sink, every scoped logger reaches the error reporter', () async {
    await getIt.reset();
    addTearDown(() async {
      await getIt.reset();
      setupServiceLocator(testConfig);
    });
    final sink = RecordingReportSink();
    setupServiceLocator(reportingConfig(sink));
    final store = ErrorReportStore(
      settingsKey: 'Test',
      storage: PlatformDeviceStorage(storage: MemoryStorage()),
    );
    await store.writeConsent(ErrorReportConsent.yes);
    getIt<ErrorReporter>().start(store);

    for (final scope in LogScope.values) {
      loggerFor(scope).error('message', tags: {'code': scope.name});
    }
    await pumpEventQueue();

    expect(sink.calls.first, 'open');
    expect(sink.calls, contains('send ${LogScope.room.name}'));
  });
}
