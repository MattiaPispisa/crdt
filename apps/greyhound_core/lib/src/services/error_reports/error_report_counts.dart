// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/foundation.dart';

@immutable
class ErrorReportCounts {
  const ErrorReportCounts({
    required this.day,
    this.sent = const {},
    this.attempts = const {},
  });

  factory ErrorReportCounts.fromJson(Map<Object?, Object?> json) {
    if (json
        case {
          _dayKey: final String day,
          _sentKey: final List<Object?> sent,
          _attemptsKey: final Map<Object?, Object?> attempts,
        }
        when sent.every((key) => key is String) &&
            attempts.entries.every(
              (entry) => entry.key is String && entry.value is int,
            )) {
      return ErrorReportCounts(
        day: day,
        sent: sent.cast<String>().toSet(),
        attempts: attempts.cast<String, int>(),
      );
    }
    return empty;
  }

  static const empty = ErrorReportCounts(day: '');

  static const _maxSent = 5;
  static const _maxAttempts = 15;
  static const _maxAttemptsPerKey = 3;

  static const _dayKey = 'day';
  static const _sentKey = 'sent';
  static const _attemptsKey = 'attempts';

  final String day;

  final Set<String> sent;

  final Map<String, int> attempts;

  ErrorReportCounts forDay(String day) =>
      day == this.day ? this : ErrorReportCounts(day: day);

  bool canSend(String key) =>
      !sent.contains(key) &&
      sent.length < _maxSent &&
      (attempts[key] ?? 0) < _maxAttemptsPerKey &&
      attempts.values.fold(0, (sum, count) => sum + count) < _maxAttempts;

  ErrorReportCounts reserve(String key) => ErrorReportCounts(
    day: day,
    sent: {...sent, key},
    attempts: {...attempts, key: (attempts[key] ?? 0) + 1},
  );

  ErrorReportCounts release(String key) => ErrorReportCounts(
    day: day,
    sent: {...sent}..remove(key),
    attempts: attempts,
  );

  Map<String, dynamic> toJson() => {
    _dayKey: day,
    _sentKey: [...sent],
    _attemptsKey: attempts,
  };
}
