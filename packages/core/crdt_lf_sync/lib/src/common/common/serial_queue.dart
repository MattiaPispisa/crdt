// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

/// Runs works one at a time, in order of arrival.
class SerialQueue {
  /// Creates an idle queue. With [startsAtOnce], a work given to an idle
  /// queue starts inside [run]; otherwise it always starts later.
  SerialQueue({bool startsAtOnce = false})
      : _startsAtOnce = startsAtOnce,
        _last = Future<void>.value(),
        _pending = 0;

  final bool _startsAtOnce;
  Future<void> _last;
  int _pending;

  /// Whether no work is running or waiting.
  bool get isIdle => _pending == 0;

  /// Runs [work] after the works already queued, and returns its outcome.
  Future<T> run<T>(FutureOr<T> Function() work) {
    final previous = _last;
    final startsNow = _startsAtOnce && isIdle;
    // `sync`: a waiting work starts before the caller of this one resumes.
    final ended = Completer<void>.sync();
    // Set before [work] starts: one that queues another must not overlap it.
    _last = ended.future;
    _pending++;

    final done =
        startsNow ? Future<T>.sync(work) : previous.then((_) => work());
    void end() {
      _pending--;
      ended.complete();
    }

    unawaited(done.then((_) => end(), onError: (Object _) => end()));
    return done;
  }
}
