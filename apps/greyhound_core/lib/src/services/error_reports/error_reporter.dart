// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:en_logger/en_logger.dart';

import 'package:greyhound_core/src/services/error_reports/error_report.dart';
import 'package:greyhound_core/src/services/error_reports/error_report_sink.dart';
import 'package:greyhound_core/src/services/error_reports/error_report_store.dart';

class ErrorReporter extends EnLoggerHandler {
  ErrorReporter({required ErrorReportSink sink})
    : _sink = sink,
      _countsQueue = _Queue(),
      _sinkQueue = _Queue();

  final ErrorReportSink _sink;
  final _Queue _countsQueue;
  final _Queue _sinkQueue;

  ErrorReportStore? _store;
  Object? _lastError;
  bool _sinkIsOpen = false;

  // Starting is an action, not a value to set.
  // ignore: use_setters_to_change_properties
  void start(ErrorReportStore store) => _store = store;

  Future<void> closeSink() => _sinkQueue.add(_closeSink);

  @override
  bool can({required Severity severity, String? prefix}) =>
      severity.atLeastError;

  @override
  Future<void> write(EnLoggerEntry entry) async {
    final error = entry.error;
    if (error != null) {
      if (identical(error, _lastError)) {
        return;
      }
      _lastError = error;
    }
    final store = _store;
    if (store == null) {
      return;
    }
    try {
      final report = ErrorReport.fromEntry(entry);
      if (report == null) {
        return;
      }
      if (!_hasConsent(store)) {
        unawaited(closeSink());
        return;
      }
      final day = clock.now().toUtc().toIso8601String().substring(0, 10);
      if (await _reserve(store, report.key, day)) {
        unawaited(
          _sinkQueue.add(
            () => _startSending(
              store,
              report,
              onNotSent: () => _release(store, report.key, day),
            ),
          ),
        );
      }
    } on Object {
      return;
    }
  }

  bool _hasConsent(ErrorReportStore store) =>
      store.readConsent() == ErrorReportConsent.yes;

  Future<bool> _reserve(ErrorReportStore store, String key, String day) async {
    var reserved = false;
    await _countsQueue.add(() async {
      final counts = store.readCounts().forDay(day);
      if (counts.canSend(key)) {
        await store.writeCounts(counts.reserve(key));
        reserved = true;
      }
    });
    return reserved;
  }

  Future<void> _release(ErrorReportStore store, String key, String day) =>
      _countsQueue.add(() async {
        final counts = store.readCounts();
        if (counts.day == day) {
          await store.writeCounts(counts.release(key));
        }
      });

  Future<void> _startSending(
    ErrorReportStore store,
    ErrorReport report, {
    required Future<void> Function() onNotSent,
  }) async {
    var ready = false;
    try {
      if (!_sinkIsOpen && _hasConsent(store)) {
        await _sink.open();
        _sinkIsOpen = true;
      }
      ready = _sinkIsOpen && _hasConsent(store);
    } finally {
      if (ready) {
        unawaited(_send(report, onNotSent: onNotSent));
      } else {
        unawaited(onNotSent());
        await _closeSink();
      }
    }
  }

  Future<void> _send(
    ErrorReport report, {
    required Future<void> Function() onNotSent,
  }) async {
    var arrived = false;
    try {
      arrived = await _sink.send(report);
    } on Object {
      arrived = false;
    }
    if (!arrived) {
      await onNotSent();
    }
  }

  Future<void> _closeSink() async {
    if (_sinkIsOpen) {
      _sinkIsOpen = false;
      await _sink.close();
    }
  }
}

class _Queue {
  Future<void> _last = Future.value();

  Future<void> add(Future<void> Function() job) =>
      _last = _last.then((_) async {
        try {
          await job();
        } on Object {
          return;
        }
      });
}
