// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

/// The failure of a call that a test makes fail on purpose.
class PlannedFailure implements Exception {
  const PlannedFailure();
}

/// What a test does before or after some calls of type [C]: wait, throw, or
/// change something meanwhile.
mixin SlowCalls<C extends Enum> {
  final Map<C, FutureOr<void> Function()> before = {};
  final Map<C, FutureOr<void> Function()> after = {};

  /// Whether a call can still take time or fail.
  bool get isSlow => before.isNotEmpty || after.isNotEmpty;

  /// Makes every call run at once again.
  void endSlowCalls() {
    before.clear();
    after.clear();
  }

  /// Runs [action] in the first call among [hooks] to [call], and only there.
  static void once<C extends Enum>(
    Map<C, FutureOr<void> Function()> hooks,
    C call,
    FutureOr<void> Function() action,
  ) {
    hooks[call] = () {
      hooks.remove(call);
      return action();
    };
  }

  /// Runs [body], with what the test does around [call].
  Future<T> slowly<T>(C call, Future<T> Function() body) async {
    await before[call]?.call();
    final result = await body();
    await after[call]?.call();
    return result;
  }
}
