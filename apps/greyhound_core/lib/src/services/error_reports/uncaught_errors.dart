// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:en_logger/en_logger.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'package:greyhound_core/src/services/error_reports/error_codes.dart';
import 'package:greyhound_core/src/services/error_reports/network_error.dart';

const _imageLibrary = 'image resource service';

void logUncaughtErrors({
  required EnLogger logger,
  bool release = kReleaseMode,
}) {
  void log(Object error, StackTrace? stackTrace, {required bool normal}) =>
      logger.error(
        'Uncaught error',
        error: error,
        stackTrace: stackTrace,
        tags: {if (!normal) 'code': ErrorCodes.uncaught},
      );

  final printFlutterError = FlutterError.onError;
  FlutterError.onError = (details) {
    if (release && details.silent) {
      return;
    }
    log(
      details.exception,
      details.stack,
      normal:
          details.silent ||
          details.library == _imageLibrary ||
          _isNormal(details.exception),
    );
    if (!release) {
      printFlutterError?.call(details);
    }
  };

  final handlePlatformError = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stackTrace) {
    log(error, stackTrace, normal: _isNormal(error));
    return release || (handlePlatformError?.call(error, stackTrace) ?? false);
  };
}

Future<void> runInErrorZone(Future<void> Function() body) {
  final done = Completer<void>();
  unawaited(
    runZonedGuarded(
      () async {
        try {
          await body();
          done.complete();
        } on Object catch (error, stackTrace) {
          done.completeError(error, stackTrace);
          rethrow;
        }
      },
      (error, stackTrace) {
        final handled =
            PlatformDispatcher.instance.onError?.call(error, stackTrace) ??
            false;
        if (!handled) {
          Zone.current.handleUncaughtError(error, stackTrace);
        }
      },
    ),
  );
  return done.future..ignore();
}

bool _isNormal(Object error) =>
    error is NetworkImageLoadException ||
    error is TimeoutException ||
    isNetworkError(error);
