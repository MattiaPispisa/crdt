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
  // A multiplication, not a shift: on the web `<<` wraps at 32 bits.
  final delay = min(
    baseDelay.inMilliseconds * (1 << min(attempts, 20)),
    maxDelay.inMilliseconds,
  );
  final jitterMs = jitter.inMilliseconds <= 0
      ? 0
      : (random ?? Random()).nextInt(jitter.inMilliseconds + 1);
  return Duration(milliseconds: delay + jitterMs);
}

/// Runs every step in order, also after one fails, then throws the first error.
Future<void> closeAll(List<FutureOr<void> Function()> steps) async {
  (Object, StackTrace)? first;
  for (final step in steps) {
    try {
      await step();
    } catch (error, stackTrace) {
      first ??= (error, stackTrace);
    }
  }
  if (first case (final error, final stackTrace)) {
    Error.throwWithStackTrace(error, stackTrace);
  }
}

/// Try to execute a function and ignore the error
Future<void> tryCatchIgnore(FutureOr<void> Function() fn) async {
  try {
    await fn();
  } catch (e) {
    // Ignore the error
  }
}
