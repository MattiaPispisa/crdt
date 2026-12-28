// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

const _limit = Duration(minutes: 1);
const _step = Duration(milliseconds: 1);

/// Enough turns for a chain of awaited `cancel()` calls.
const _turns = 10;

/// Runs the whole test [body] in fake time, so it awaits futures and delays
/// as usual: a delay moves the clock.
///
/// Unlike `fakeAsync`, it goes past an awaited `StreamSubscription.cancel()`.
/// Fails the test when [body] takes more than one minute of fake time, or
/// leaves an error that nothing handles.
Future<void> inFakeTime(Future<void> Function() body) async {
  final async = FakeAsync();
  void Function()? result;
  async.run(
    (_) => unawaited(
      body().then<void>(
        (_) => result = () {},
        onError: (Object error, StackTrace stackTrace) =>
            result = () => Error.throwWithStackTrace(error, stackTrace),
      ),
    ),
  );

  await _flush(async);
  while (result == null) {
    if (async.elapsed >= _limit) {
      fail('The test is still running after $_limit of fake time');
    }
    async.elapse(_step);
    await _flush(async);
  }
  result!();
}

/// Lets [duration] of fake time pass; by default, enough for what needs no
/// long timer.
Future<void> elapse([Duration duration = const Duration(milliseconds: 20)]) =>
    Future<void>.delayed(duration);

/// Runs what is ready, without moving the clock.
Future<void> _flush(FakeAsync async) async {
  for (var i = 0; i < _turns; i++) {
    async.flushMicrotasks();
    // A turn of the real queue, where the future of `cancel()` completes.
    // Never a timer: browsers slow down nested ones.
    await Future<void>.microtask(() {});
  }
  async.flushMicrotasks();
}
