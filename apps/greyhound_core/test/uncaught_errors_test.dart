// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:en_logger/en_logger.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/services/error_reports/error_report.dart';
import 'package:greyhound_core/src/services/error_reports/uncaught_errors.dart';

final _stack = StackTrace.fromString('the stack');

class _Hooks {
  _Hooks({required bool release}) {
    final flutterBefore = FlutterError.onError;
    final platformBefore = PlatformDispatcher.instance.onError;
    addTearDown(() {
      FlutterError.onError = flutterBefore;
      PlatformDispatcher.instance.onError = platformBefore;
    });
    FlutterError.onError = printed.add;
    PlatformDispatcher.instance.onError = null;
    logUncaughtErrors(
      logger: EnLogger(handlers: [_memory]),
      release: release,
    );
  }

  final MemoryLogHandler _memory = MemoryLogHandler();

  final List<FlutterErrorDetails> printed = [];

  List<EnLoggerEntry> get logged => _memory.entries;

  bool platformError(Object error) =>
      PlatformDispatcher.instance.onError!(error, _stack);
}

/// The errors that nobody handled while [body] ran.
Future<List<Object>> _unhandledIn(Future<void> Function() body) async {
  final unhandled = <Object>[];
  await runZonedGuarded(() async {
    await body();
    await pumpEventQueue();
  }, (error, _) => unhandled.add(error));
  return unhandled;
}

void main() {
  group('logUncaughtErrors', () {
    for (final release in [false, true]) {
      final build = release ? 'release' : 'debug';

      test('logs a Flutter error once, in a $build build', () async {
        final hooks = _Hooks(release: release);
        final details = FlutterErrorDetails(
          exception: StateError('cause'),
          stack: _stack,
        );

        FlutterError.reportError(details);
        await pumpEventQueue();

        final entry = hooks.logged.single;
        expect(entry.severity, Severity.error);
        expect(entry.tags['code'], ErrorReport.uncaughtCode);
        expect(entry.error, same(details.exception));
        expect(entry.stackTrace, same(_stack));
        // A release build prints the log, the others what Flutter prints.
        expect(hooks.printed, release ? isEmpty : [same(details)]);
      });

      test('logs a platform error once, in a $build build', () async {
        final hooks = _Hooks(release: release);
        final error = StateError('cause');

        // `false` leaves the printing to the engine.
        expect(hooks.platformError(error), release);
        await pumpEventQueue();

        final entry = hooks.logged.single;
        expect(entry.tags['code'], ErrorReport.uncaughtCode);
        expect(entry.error, same(error));
        expect(entry.stackTrace, same(_stack));
      });

      test('logs a silent Flutter error only where Flutter prints it, in a '
          '$build build', () async {
        final hooks = _Hooks(release: release);
        final details = FlutterErrorDetails(
          exception: StateError('cause'),
          silent: true,
        );

        FlutterError.reportError(details);
        await pumpEventQueue();

        expect([
          for (final entry in hooks.logged) entry.tags,
        ], release ? isEmpty : [isEmpty]);
        expect(hooks.printed, release ? isEmpty : [same(details)]);
      });
    }

    test('gives no code to an error of normal use', () async {
      final hooks = _Hooks(release: true);
      final cause = StateError('cause');

      FlutterError.reportError(
        FlutterErrorDetails(
          exception: cause,
          library: 'image resource service',
        ),
      );
      final errors = [
        NetworkImageLoadException(
          statusCode: 404,
          uri: Uri.parse('https://example.com/a.png'),
        ),
        TimeoutException('slow'),
        const SocketException('offline'),
        const HttpException('closed'),
        const HandshakeException('refused'),
        const WebSocketException('closed'),
      ];
      for (final error in errors) {
        FlutterError.reportError(FlutterErrorDetails(exception: error));
        hooks.platformError(error);
      }
      await pumpEventQueue();

      expect(hooks.logged, hasLength(1 + 2 * errors.length));
      for (final entry in hooks.logged) {
        expect(entry.tags, isEmpty, reason: '${entry.error}');
      }
    });
  });

  group('runInErrorZone', () {
    for (final release in [false, true]) {
      final build = release ? 'release' : 'debug';

      test('logs an async error once, in a $build build', () async {
        final hooks = _Hooks(release: release);
        final error = StateError('cause');

        final unhandled = await _unhandledIn(
          () => runInErrorZone(() async {
            unawaited(Future<void>.error(error, _stack));
          }),
        );

        final entry = hooks.logged.single;
        expect(entry.tags['code'], ErrorReport.uncaughtCode);
        expect(entry.error, same(error));
        expect(entry.stackTrace, same(_stack));
        // A release build prints the log, the others what the platform prints.
        expect(unhandled, release ? isEmpty : [same(error)]);
      });

      test('logs the error of a body that fails once, and gives it to who '
          'waits, in a $build build', () async {
        final hooks = _Hooks(release: release);
        final error = StateError('cause');
        Future<void> fail() => runInErrorZone(() async => throw error);

        final unhandled = await _unhandledIn(() async {
          unawaited(fail());
        });

        expect(hooks.logged.single.error, same(error));
        expect(unhandled, release ? isEmpty : [same(error)]);

        await _unhandledIn(() => expectLater(fail(), throwsA(same(error))));
      });
    }
  });
}
