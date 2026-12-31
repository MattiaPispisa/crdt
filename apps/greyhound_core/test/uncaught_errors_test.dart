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

import 'package:greyhound_core/src/logging/uncaught_errors.dart';

final _stack = StackTrace.fromString('the stack');

void main() {
  late MemoryLogHandler memory;

  Future<void> listen({
    bool isWeb = false,
    Future<void> Function()? body,
  }) async {
    await logUncaughtErrors(
      EnLogger(handlers: [memory]),
      body ?? () async {},
      isWeb: isWeb,
    );
    await pumpEventQueue();
  }

  bool platformError(Object error) =>
      PlatformDispatcher.instance.onError!(error, _stack);

  setUp(() {
    memory = MemoryLogHandler();
    final flutterBefore = FlutterError.onError;
    final platformBefore = PlatformDispatcher.instance.onError;
    addTearDown(() {
      FlutterError.onError = flutterBefore;
      PlatformDispatcher.instance.onError = platformBefore;
    });
  });

  void expectError(Object error) {
    final entry = memory.entries.single;
    expect(entry.severity, Severity.error);
    expect(entry.message, 'Uncaught error');
    expect(entry.error, same(error));
    expect(entry.stackTrace, same(_stack));
  }

  test('logs a Flutter error', () async {
    await listen();
    final error = StateError('cause');
    FlutterError.reportError(
      FlutterErrorDetails(exception: error, stack: _stack),
    );
    await pumpEventQueue();

    expectError(error);
  });

  test('logs a platform error', () async {
    await listen();
    final error = StateError('cause');
    expect(platformError(error), isTrue);
    await pumpEventQueue();

    expectError(error);
  });

  test('logs an async error on the web', () async {
    final error = StateError('cause');
    await listen(
      isWeb: true,
      body: () async => unawaited(Future<void>.error(error, _stack)),
    );

    expectError(error);
  });

  test('logs the error of a start that fails on the web', () async {
    final error = StateError('cause');
    unawaited(
      listen(
        isWeb: true,
        body: () async => Error.throwWithStackTrace(error, _stack),
      ),
    );
    await pumpEventQueue();

    expectError(error);
  });

  test('ignores a silent Flutter error', () async {
    await listen();
    FlutterError.reportError(
      FlutterErrorDetails(exception: StateError('cause'), silent: true),
    );
    await pumpEventQueue();

    expect(memory.entries, isEmpty);
  });

  test('logs a normal error as a warning', () async {
    await listen();
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: StateError('cause'),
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
    ]..forEach(platformError);
    await pumpEventQueue();

    expect(memory.entries, hasLength(1 + errors.length));
    for (final entry in memory.entries) {
      expect(entry.severity, Severity.warning, reason: entry.message);
    }
  });
}
