// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart' show ErrorMessage;
import 'package:en_logger/en_logger.dart';
import 'package:flutter/foundation.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:hive/hive.dart';
import 'package:ninja_greyhound_client/saved_error_reports.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry/sentry.dart';

// Its name is its own: on the web both greyhound apps share one origin.
const _boxName = 'ninja_error_reports';
const _entry = 'reports';

/// A [SentryHandler] in a release build with a [dsn], otherwise `null`.
SentryHandler? createSentryHandler({
  required bool isRelease,
  required String dsn,
}) => isRelease && dsn.isNotEmpty ? SentryHandler(dsn: dsn) : null;

/// Sends the errors of the log to a Sentry project: each one once a day, and
/// at most five a day.
///
/// The privacy policy lists what a report holds. It never has the text of the
/// error or the tags of the log.
class SentryHandler extends EnLoggerHandler {
  /// Sends to the project of [dsn], through [transport] when given.
  SentryHandler({required String dsn, Transport? transport})
    : _dsn = dsn,
      _transport = transport,
      super(handlerId: errorReportHandlerId);

  final String _dsn;
  final Transport? _transport;
  SentryClient? _client;
  Object? _lastError;

  @override
  bool can({required Severity severity, String? prefix}) =>
      severity.atLeastError;

  @override
  Future<void> write(EnLoggerEntry entry) async {
    final error = entry.error;
    // An error can be logged where it fails, and again as uncaught.
    if (error != null && identical(error, _lastError)) {
      return;
    }
    _lastError = error;
    try {
      final message = error == null
          ? entry.message
          : '${entry.message} (${_typeOf(error)})';
      final frames = _frame
          .allMatches('${entry.stackTrace ?? ''}')
          .map((match) => match[0]!)
          .toList();
      if (await _count([message, ...frames.take(5)].join('\n'))) {
        await _send(message, frames);
      }
    } on Object catch (_) {
      // A log here would come back to this handler.
    }
  }

  /// Counts the report of [key]; `false` when it cannot be sent today.
  // An open box never sees what another tab writes, so each call opens it
  // again.
  Future<bool> _count(String key) async {
    final today = clock.now().toUtc().toIso8601String().substring(0, 10);
    final box = await Hive.openBox<Object?>(_boxName);
    try {
      final saved = SavedErrorReports.tryFromJson(box.get(_entry));
      final reports = saved != null && saved.day == today
          ? saved
          : SavedErrorReports(day: today);
      if (!reports.canSend(key)) {
        return false;
      }
      await box.put(_entry, reports.withKey(key).toJson());
      return true;
    } finally {
      await box.close();
    }
  }

  Future<void> _send(String message, List<String> frames) async {
    final client = _client ??= await _createClient();
    await client.captureEvent(
      SentryEvent(
        message: SentryMessage(message),
        level: SentryLevel.error,
        contexts: Contexts(
          operatingSystem: SentryOperatingSystem(
            name: defaultTargetPlatform == TargetPlatform.android
                ? 'Android'
                : defaultTargetPlatform.name,
          ),
        ),
      ),
      stackTrace: frames.isEmpty ? null : frames.join('\n'),
    );
  }

  Future<SentryClient> _createClient() async {
    final app = await PackageInfo.fromPlatform();
    final build = app.buildNumber;
    final options = SentryOptions(dsn: _dsn)
      ..environment = 'production'
      ..release = [
        'ninja_greyhound@${app.version}',
        if (build.isNotEmpty) build,
      ].join('+')
      ..dist = build.isEmpty ? null : build
      ..sendDefaultPii = false
      ..sendClientReports = false
      ..attachStacktrace = false;
    if (_transport case final transport?) {
      options.transport = transport;
    }
    return SentryClient(options);
  }
}

// Keeps the text of the error out of a report: on the web a stack trace starts
// with it. Only the lines that name a place in the code pass.
final _frame = RegExp(
  r'^(?:#\d+ .+ \(\S+:\d+\)' // Dart VM
  r'|    at (?:.+ \()?\S+://\S+:\d+:\d+\)?' // Chrome
  r'|\S*@\S+://\S+:\d+:\d+)$', // Firefox and Safari
  multiLine: true,
);

// dart2js minifies `runtimeType`.
String _typeOf(Object error) => switch (error) {
  StateError() => 'StateError',
  RangeError() => 'RangeError',
  ArgumentError() => 'ArgumentError',
  TypeError() => 'TypeError',
  NoSuchMethodError() => 'NoSuchMethodError',
  UnsupportedError() => 'UnsupportedError',
  FormatException() => 'FormatException',
  FlutterError() => 'FlutterError',
  CrdtException() => 'CrdtException',
  ErrorMessage() => 'ErrorMessage',
  _ => '${error.runtimeType}',
};
