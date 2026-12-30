// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:greyhound_core/src/services/error_reports/device_storage.dart';
import 'package:greyhound_core/src/services/error_reports/error_report_counts.dart';

enum ErrorReportConsent { notAsked, yes, no }

class ErrorReportStore {
  ErrorReportStore({
    required String settingsKey,
    required DeviceStorage storage,
  }) : _consentKey = '$settingsKey.errorReportsConsent',
       _countsKey = '$settingsKey.errorReports',
       _storage = storage;

  final String _consentKey;
  final String _countsKey;
  final DeviceStorage _storage;

  ErrorReportConsent readConsent() =>
      ErrorReportConsent.values.asNameMap()[_read(_consentKey)] ??
      ErrorReportConsent.notAsked;

  Future<void> writeConsent(ErrorReportConsent consent) =>
      _storage.write(_consentKey, consent.name);

  ErrorReportCounts readCounts() {
    try {
      final Object? json = jsonDecode(_read(_countsKey) ?? '');
      if (json is Map) {
        return ErrorReportCounts.fromJson(json);
      }
    } on FormatException {
      return ErrorReportCounts.empty;
    }
    return ErrorReportCounts.empty;
  }

  Future<void> writeCounts(ErrorReportCounts counts) =>
      _storage.write(_countsKey, jsonEncode(counts.toJson()));

  String? _read(String key) {
    try {
      return _storage.read(key);
    } on Object {
      return null;
    }
  }
}
