// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:test/test.dart';

/// Waits for an event of [events] after which [done] is true; returns at once
/// when it already is. Fails the test after [limit].
///
/// Only for real sockets and real WebRTC: with the fakes, use `inFakeTime`.
Future<void> waitFor(
  Stream<Object?> events,
  bool Function() done, {
  Duration limit = const Duration(seconds: 20),
}) async {
  if (done()) {
    return;
  }
  await events
      .firstWhere((_) => done())
      .timeout(limit, onTimeout: () => fail('Not reached within $limit'));
}
