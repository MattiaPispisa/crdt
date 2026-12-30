// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:developer' as developer;

import 'package:en_logger/en_logger.dart';
import 'package:flutter/foundation.dart';

/// An area of the app with its own logger and log prefix.
///
/// Get the logger of an area with `loggerFor`.
enum LogScope {
  /// Startup and app-wide setup.
  app('App'),

  /// Navigation: locations, redirects, unknown paths.
  router('Router'),

  /// Opening and closing a room, and its local storage.
  room('Room'),

  /// The sync client and its connection status.
  sync('Sync'),

  /// Peers joining and leaving a room.
  awareness('Awareness'),

  /// Changes to the user's settings.
  settings('Settings'),

  /// Exported files.
  export('Export'),

  uncaught('Uncaught');

  const LogScope(this.prefix);

  /// The prefix of every log of this area.
  final String prefix;
}

/// The handler that keeps the logs visible in a release build.
const _printHandlerId = 'print';

/// The root logger of the app: it writes to the developer console with
/// `[SNAKE_CASE]` prefixes.
///
/// The developer console is empty in a release build, so there warnings and
/// errors also go to [printLog], with no colors: in a web app, the browser
/// console. [release] is `true` in a release build.
EnLogger createAppLogger({
  bool release = kReleaseMode,
  void Function(Object? line) printLog = print,
  DeveloperLogCallback developerLog = developer.log,
}) {
  final logger = EnLogger(
    defaultPrefixFormat: const PrefixFormat.snakeSquare(),
    config: const EnLoggerConfig(
      handlers: {
        _printHandlerId: EnLoggerHandlerConfig(minSeverity: Severity.warning),
      },
    ),
  )..addHandler(_DeveloperLogHandler(developerLog));
  if (release) {
    logger.addHandler(
      PrintLogHandler.custom(
        handlerId: _printHandlerId,
        printCallback: printLog,
        useColors: false,
      ),
    );
  }
  return logger;
}

class _DeveloperLogHandler extends EnLoggerHandler {
  _DeveloperLogHandler(DeveloperLogCallback developerLog)
    : _handler = DevLogHandler.custom(logCallback: developerLog);

  final DevLogHandler _handler;

  @override
  bool can({required Severity severity, String? prefix}) =>
      prefix != LogScope.uncaught.prefix;

  @override
  void write(EnLoggerEntry entry) => _handler.write(entry);
}
