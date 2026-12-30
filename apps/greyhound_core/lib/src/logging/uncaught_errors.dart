// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';

import 'package:en_logger/en_logger.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Runs [body], and logs to [logger] the errors that nobody handles.
///
/// A normal one, such as a network error, is a warning. The log replaces what
/// Flutter prints. [isWeb] is `true` in a web app.
Future<void> logUncaughtErrors(
  EnLogger logger,
  Future<void> Function() body, {
  bool isWeb = kIsWeb,
}) {
  void log(Object error, StackTrace? stackTrace, {bool isImage = false}) {
    if (isImage || _isNormal(error)) {
      logger.warning('Uncaught error: $error');
    } else {
      logger.error('Uncaught error', error: error, stackTrace: stackTrace);
    }
  }

  FlutterError.onError = (details) {
    if (!details.silent) {
      log(
        details.exception,
        details.stack,
        isImage: details.library == 'image resource service',
      );
    }
  };
  PlatformDispatcher.instance.onError = (error, stackTrace) {
    log(error, stackTrace);
    return true;
  };
  // The web never calls `PlatformDispatcher.onError`.
  return isWeb ? runZonedGuarded(body, log)! : body();
}

bool _isNormal(Object error) =>
    error is NetworkImageLoadException ||
    error is TimeoutException ||
    error is SocketException ||
    error is HttpException ||
    error is TlsException ||
    error is WebSocketException;
