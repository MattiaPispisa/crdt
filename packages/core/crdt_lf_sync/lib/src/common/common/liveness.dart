// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:clock/clock.dart';

/// Tells whether the other side of a link is still alive.
class Liveness {
  /// The link expires once silent for longer than [timeout].
  Liveness({required Duration timeout})
      : _timeout = timeout,
        _lastActivity = clock.now();

  /// Bytes per second a large upload is given time for.
  static const int minUploadRate = 64 * 1024;

  /// The most timeouts a silent link is given, uploads included.
  static const int maxTimeouts = 10;

  final Duration _timeout;
  DateTime _lastActivity;
  DateTime? _uploadEnd;

  /// The time of the last sign of life.
  DateTime get lastActivity => _lastActivity;

  /// Records a sign of life.
  void touch() {
    _lastActivity = clock.now();
  }

  /// Delays the expiry by the time [bytes] take at [minUploadRate].
  ///
  /// A transport may take a frame at once and upload it later. The ping sent
  /// after a large message waits behind it, and so does its pong.
  void noteUpload(int bytes) {
    final now = clock.now();
    final doneBy = _uploadEnd;
    final start = doneBy != null && doneBy.isAfter(now) ? doneBy : now;
    final micros = bytes * Duration.microsecondsPerSecond ~/ minUploadRate;
    _uploadEnd = start.add(Duration(microseconds: micros));
  }

  /// Whether the link has been silent for too long.
  bool get isExpired =>
      clock.now().difference(_lastActivity) > _timeout + _grace;

  /// The time an upload still in progress after [lastActivity] adds to the
  /// timeout.
  Duration get _grace {
    final doneBy = _uploadEnd;
    if (doneBy == null || !doneBy.isAfter(_lastActivity)) {
      return Duration.zero;
    }
    final grace = doneBy.difference(_lastActivity);
    final bound = _timeout * (maxTimeouts - 1);
    return grace < bound ? grace : bound;
  }
}
