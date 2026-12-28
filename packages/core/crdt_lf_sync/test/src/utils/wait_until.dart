// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:test/test.dart';

/// Waits until [condition] holds, and checks it at each turn of the event
/// queue. Fails with [reason] after [maxTurns].
///
/// Only for a condition that no event announces and no timer delays: await
/// the event, or use `fakeTime`, in the other cases.
Future<void> waitUntil(
  FutureOr<bool> Function() condition, {
  required String reason,
  int maxTurns = 200,
}) async {
  for (var turn = 0; turn < maxTurns; turn++) {
    if (await condition()) {
      return;
    }
    await Future<void>.delayed(Duration.zero);
  }
  fail('Not met after $maxTurns turns of the event queue: $reason');
}
