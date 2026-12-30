// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_core/src/services/error_reports/error_report.dart';

abstract interface class ErrorReportSink {
  Future<void> open();

  Future<bool> send(ErrorReport report);

  Future<void> close();
}
