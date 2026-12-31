// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart' show ErrorMessage;
import 'package:dart_time/dart_time.dart';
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
const _maxPerDay = 5;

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
  Box<Object?>? _box;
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
      final message = _messageOf(entry);
      final frames = _framesOf(entry);
      final key = [message, ...frames.take(5)].join('\n');
      final today = await _readReports();
      if (_canSend(key, today)) {
        // Before the sending: a report that fails is not tried again.
        await _saveReports(today.copyWith(keys: [...today.keys, key]));
        await _send(message, frames);
      }
    } on Object catch (_) {
      // A log here would come back to this handler.
    }
  }

  @override
  Future<void> onClose() async {
    final (client, box) = (_client, _box);
    _client = null;
    _box = null;
    client?.close();
    await box?.close();
  }

  bool _canSend(String key, SavedErrorReports today) =>
      today.keys.length < _maxPerDay && !today.keys.contains(key);

  /// The reports of today, in UTC.
  Future<SavedErrorReports> _readReports() async {
    final now = clock.now().toUtc();
    final json = (await _openBox()).get(_entry);
    final saved = json is Map ? SavedErrorReports.fromJson(json.cast()) : null;
    return saved != null && saved.day.isSameDay(now)
        ? saved
        : SavedErrorReports(day: now);
  }

  Future<void> _saveReports(SavedErrorReports reports) async =>
      (await _openBox()).put(_entry, reports.toJson());

  Future<Box<Object?>> _openBox() async =>
      _box ??= await Hive.openBox<Object?>(_boxName);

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

List<String> _framesOf(EnLoggerEntry entry) => [
  for (final match in _frame.allMatches('${entry.stackTrace ?? ''}')) match[0]!,
];

String _messageOf(EnLoggerEntry entry) => switch (entry.error) {
  null => entry.message,
  final error => '${entry.message} (${_typeOf(error)})',
};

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
