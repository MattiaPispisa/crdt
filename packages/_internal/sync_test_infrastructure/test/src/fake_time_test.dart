// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

const _hour = Duration(hours: 1);

void main() {
  group('fakeTime', () {
    test('moves the clock only when asked, timers included', () {
      return fakeTime((time) async {
        var fired = false;
        time.run(() => Timer(_hour, () => fired = true));

        await time.flush();
        expect(fired, isFalse);
        expect(time.async.elapsed, Duration.zero);

        await time.elapse(_hour, step: const Duration(minutes: 7));
        expect(fired, isTrue);
        expect(time.async.elapsed, _hour);
      });
    });

    test('goes past an awaited cancel', () {
      return fakeTime((time) async {
        var cancelled = false;
        time.run(() {
          final subscription = StreamController<int>().stream.listen(null);
          unawaited(subscription.cancel().then((_) => cancelled = true));
        });

        await time.flush();

        expect(cancelled, isTrue);
      });
    });

    test('completes with the value of the body', () {
      return fakeTime((time) async {
        final value = await time.complete(
          () => Future<int>.delayed(const Duration(seconds: 1), () => 7),
        );

        expect(value, 7);
        expect(time.async.elapsed, const Duration(seconds: 1));
      });
    });

    test('completes with the error of the body', () {
      return fakeTime((time) async {
        await expectLater(
          time.complete<void>(() async => throw const FormatException('x')),
          throwsFormatException,
        );
      });
    });

    test('fails when the future is pending at the limit', () {
      return fakeTime((time) async {
        await expectLater(
          time.complete(
            () => Completer<void>().future,
            limit: const Duration(seconds: 1),
          ),
          throwsA(isA<TestFailure>()),
        );
        expect(time.async.elapsed, const Duration(seconds: 1));
      });
    });
  });

  group('inFakeTime', () {
    test('a delay moves the clock, not the wall', () {
      final watch = Stopwatch()..start();
      return inFakeTime(() async {
        await Future<void>.delayed(const Duration(seconds: 30));
      }).then(
        (_) => expect(watch.elapsed, lessThan(const Duration(seconds: 30))),
      );
    });

    test('fails when the body takes more than one minute', () async {
      await expectLater(
        inFakeTime(() => Completer<void>().future),
        throwsA(isA<TestFailure>()),
      );
    });
  });
}
