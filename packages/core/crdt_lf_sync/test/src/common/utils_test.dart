// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:test/test.dart';

void main() {
  group('generateSessionId', () {
    test('returns 22 URL-safe characters, new at each call', () {
      final ids = {for (var i = 0; i < 100; i++) generateSessionId()};

      expect(ids, hasLength(100));
      expect(ids, everyElement(matches(RegExp(r'^[A-Za-z0-9_-]{22}$'))));
    });
  });

  group('tryCatchIgnore', () {
    test('runs the function on the happy path', () async {
      var ran = false;
      await tryCatchIgnore(() {
        ran = true;
      });
      expect(ran, isTrue);
    });

    test('swallows synchronous and asynchronous errors', () async {
      await expectLater(
        tryCatchIgnore(() => throw Exception('sync')),
        completes,
      );
      await expectLater(
        tryCatchIgnore(() => Future<void>.error(Exception('async'))),
        completes,
      );
    });
  });
  group('backoffDelay', () {
    test('a large base doubles without wrapping, up to maxDelay', () {
      // 4096 ms << 20 is 2^32, which a 32-bit shift wraps to 0.
      expect(
        backoffDelay(
          20,
          baseDelay: const Duration(milliseconds: 4096),
          maxDelay: const Duration(seconds: 10),
          jitter: Duration.zero,
        ),
        const Duration(seconds: 10),
      );
    });
  });
}
