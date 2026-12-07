// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:math';

/// Generates a URL-safe, unguessable session identifier.
///
/// 16 bytes (128 bits) from a cryptographically secure RNG, base64url-encoded
/// with the `==` padding stripped (22 chars). The id is generated server-side,
/// echoed to the client and used as a broadcast identity, so it must be
/// unpredictable — hence [Random.secure] rather than [Random.new].
String generateSessionId() {
  final random = Random.secure();
  final values = List<int>.generate(16, (i) => random.nextInt(256));
  return base64Url.encode(values).substring(0, 22);
}

/// The delay before the reconnect attempt number [attempts] (0-based).
///
/// Exponential backoff with jitter:
/// `min(baseDelay * 2^attempts, maxDelay) + random(jitter)`.
Duration backoffDelay(
  int attempts, {
  required Duration baseDelay,
  required Duration maxDelay,
  required Duration jitter,
  Random? random,
}) {
  // Cap the shift so the doubling cannot overflow.
  final shift = min(attempts, 20);
  final delay = min(
    baseDelay.inMilliseconds << shift,
    maxDelay.inMilliseconds,
  );
  final jitterMs = jitter.inMilliseconds <= 0
      ? 0
      : (random ?? Random()).nextInt(jitter.inMilliseconds + 1);
  return Duration(milliseconds: delay + jitterMs);
}

/// Try to execute a function and ignore the error
Future<void> tryCatchIgnore(FutureOr<void> Function() fn) async {
  try {
    await fn();
  } catch (e) {
    // Ignore the error
  }
}
