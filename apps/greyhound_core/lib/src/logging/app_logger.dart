// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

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
  export('Export');

  const LogScope(this.prefix);

  /// The prefix of every log of this area.
  final String prefix;
}

/// The handler that keeps the logs visible in a release build.
const _printHandlerId = 'print';

/// The [EnLoggerHandler.handlerId] of `GreyhoundConfig.errorReportHandler`.
const errorReportHandlerId = 'errorReports';

/// The configuration of the app loggers, with the error reports on or off.
EnLoggerConfig appLoggerConfig({required bool errorReports}) => EnLoggerConfig(
  handlers: {
    _printHandlerId: const EnLoggerHandlerConfig(minSeverity: Severity.warning),
    errorReportHandlerId: EnLoggerHandlerConfig(enabled: errorReports),
  },
);

/// The root logger of the app: it writes to the developer console with
/// `[SNAKE_CASE]` prefixes.
///
/// The developer console is empty in a release build, so there warnings and
/// errors also go to [printLog], with no colors: in a web app, the browser
/// console. [release] is `true` in a release build.
EnLogger createAppLogger({
  bool release = kReleaseMode,
  void Function(Object? line) printLog = print,
}) {
  final logger = EnLogger(
    defaultPrefixFormat: const PrefixFormat.snakeSquare(),
    config: appLoggerConfig(errorReports: false),
  )..addHandler(DevLogHandler());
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
