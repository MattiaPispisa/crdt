// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:greyhound_core/greyhound_core.dart';

/// Records the calls it receives, and sends nothing.
class RecordingReportSink implements ErrorReportSink {
  /// The calls, in the order they ended for [open] and [close], and started
  /// for [send].
  final List<String> calls = [];

  /// The reports received by [send].
  final List<ErrorReport> reports = [];

  /// Runs inside [open].
  FutureOr<void> Function() onOpen = () {};

  /// Gives the result of [send].
  FutureOr<bool> Function() onSend = () => true;

  /// Runs inside [close].
  FutureOr<void> Function() onClose = () {};

  @override
  Future<void> open() async {
    await onOpen();
    calls.add('open');
  }

  @override
  Future<bool> send(ErrorReport report) async {
    calls.add('send ${report.code}');
    reports.add(report);
    return onSend();
  }

  @override
  Future<void> close() async {
    await onClose();
    calls.add('close');
  }
}
