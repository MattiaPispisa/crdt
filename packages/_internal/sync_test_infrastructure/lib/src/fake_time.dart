// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

/// Runs the test [body] with a clock that only [FakeTime] moves.
///
/// Unlike `fakeAsync`, it goes past an awaited `StreamSubscription.cancel()`,
/// so a client can close a transport and reconnect. An error that nothing
/// handles in the fake zone fails the test.
Future<void> fakeTime(Future<void> Function(FakeTime time) body) async {
  final time = FakeTime._();
  await body(time);
  await time.flush();
}

/// Runs the whole test [body] in the fake zone of [fakeTime], so it awaits
/// futures and delays as usual: a delay moves the clock.
///
/// Fails the test when [body] takes more than one minute of fake time.
Future<void> inFakeTime(Future<void> Function() body) => fakeTime(
      (time) => time.complete(body, step: const Duration(milliseconds: 1)),
    );

/// The clock of one [fakeTime] test.
///
/// Create and use the objects under test inside [run] or [complete]. Await
/// their futures only through [complete]: the others never complete outside
/// the fake zone.
class FakeTime {
  FakeTime._() : async = FakeAsync();

  /// The longest jump of the clock between two flushes. A timer fires on
  /// time; what follows an awaited `cancel()` can be late by one step.
  static const defaultStep = Duration(milliseconds: 10);

  /// Enough turns for a chain of awaited `cancel()` calls.
  static const _turns = 10;

  /// The zone below, for the timers still active and the time elapsed.
  final FakeAsync async;

  /// Runs [body] in the fake zone.
  T run<T>(T Function() body) => async.run((_) => body());

  /// Runs what is ready, without moving the clock.
  Future<void> flush() async {
    for (var i = 0; i < _turns; i++) {
      async.flushMicrotasks();
      // A turn of the real queue, where the future of `cancel()` completes.
      // Never a timer: browsers slow down nested ones.
      await Future<void>.microtask(() {});
    }
    async.flushMicrotasks();
  }

  /// Moves the clock by [duration], reconnects included.
  Future<void> elapse(Duration duration, {Duration step = defaultStep}) async {
    final end = async.elapsed + duration;
    await flush();
    while (async.elapsed < end) {
      final left = end - async.elapsed;
      async.elapse(left < step ? left : step);
      await flush();
    }
  }

  /// Runs [body] in the fake zone and moves the clock until its future
  /// completes. Fails the test after [limit].
  Future<T> complete<T>(
    Future<T> Function() body, {
    Duration limit = const Duration(minutes: 1),
    Duration step = defaultStep,
  }) async {
    T Function()? result;
    run(
      () => unawaited(
        body().then<void>(
          (value) => result = () => value,
          onError: (Object error, StackTrace stackTrace) =>
              result = () => Error.throwWithStackTrace(error, stackTrace),
        ),
      ),
    );

    final end = async.elapsed + limit;
    await flush();
    while (result == null) {
      if (async.elapsed >= end) {
        fail('The future is still pending after $limit of fake time');
      }
      await elapse(step, step: step);
    }
    return result!();
  }
}
