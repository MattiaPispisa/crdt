// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:math';

import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:test/test.dart';

/// Gives the lowest or the highest value it can.
class _EdgeRandom implements Random {
  const _EdgeRandom.lowest() : _highest = false;

  const _EdgeRandom.highest() : _highest = true;

  final bool _highest;

  @override
  int nextInt(int max) => _highest ? max - 1 : 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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

  group('closeAll', () {
    test('waits for each step before the next', () async {
      final log = <String>[];

      await closeAll([
        () async {
          await Future<void>.delayed(Duration.zero);
          log.add('first');
        },
        () => log.add('second'),
      ]);

      expect(log, ['first', 'second']);
    });

    test('runs every step, then throws the first error with its stack',
        () async {
      var ran = false;
      final stack = StackTrace.fromString('first stack');

      try {
        await closeAll([
          () => Future<void>.error(const FormatException('first'), stack),
          () => throw ArgumentError('second'),
          () => ran = true,
        ]);
        fail('closeAll completed');
      } on FormatException catch (_, thrownStack) {
        expect(thrownStack.toString(), contains('first stack'));
      }
      expect(ran, isTrue);
    });
  });

  group('backoffDelay', () {
    test('doubles per attempt up to maxDelay', () {
      Duration delay(int attempts) => backoffDelay(
            attempts,
            baseDelay: const Duration(milliseconds: 100),
            maxDelay: const Duration(milliseconds: 800),
            jitter: Duration.zero,
          );

      expect(
        [0, 1, 2, 3, 50].map(delay),
        [100, 200, 400, 800, 800].map((ms) => Duration(milliseconds: ms)),
      );
    });

    test('adds a jitter between zero and its maximum, both included', () {
      const base = Duration(seconds: 1);
      const jitter = Duration(milliseconds: 100);

      Duration delay(Random random) => backoffDelay(
            0,
            baseDelay: base,
            maxDelay: base,
            jitter: jitter,
            random: random,
          );

      expect(delay(const _EdgeRandom.lowest()), base);
      expect(delay(const _EdgeRandom.highest()), base + jitter);
    });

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
