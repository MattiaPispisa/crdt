// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:clock/clock.dart';
import 'package:ninja_greyhound_server/ninja_greyhound_server.dart';
import 'package:test/test.dart';

void main() {
  late DateTime now;

  setUp(() => now = DateTime(2025));

  T at<T>(Duration elapsed, T Function() body) =>
      withClock(Clock.fixed(now.add(elapsed)), body);

  void fail(Attempts attempts, String address, int times) {
    for (var i = 0; i < times; i++) {
      attempts.fail(address);
    }
  }

  test('blocks an address at the tenth wrong code', () {
    at(Duration.zero, () {
      final attempts = Attempts();

      fail(attempts, 'a', 9);
      expect(attempts.isBlocked('a'), isFalse);

      attempts.fail('a');
      expect(attempts.isBlocked('a'), isTrue);
      expect(attempts.isBlocked('b'), isFalse);
    });
  });

  test('blocks until the minute of the first wrong code ends', () {
    final attempts = Attempts();
    at(Duration.zero, () => attempts.fail('a'));
    at(const Duration(seconds: 30), () => fail(attempts, 'a', 9));

    expect(
      at(const Duration(milliseconds: 59999), () => attempts.isBlocked('a')),
      isTrue,
    );
    at(const Duration(minutes: 1), () {
      expect(attempts.isBlocked('a'), isFalse);
      attempts.fail('a');
      expect(attempts.isBlocked('a'), isFalse);
    });
  });

  test('remembers a bounded number of addresses', () {
    at(Duration.zero, () {
      final attempts = Attempts();

      for (var i = 0; i <= Attempts.maxAddresses; i++) {
        attempts.fail('ip-$i');
      }

      expect(attempts.length, Attempts.maxAddresses);
    });
  });

  test('forgets the oldest window first, not the oldest address', () {
    final attempts = Attempts();
    at(Duration.zero, () {
      attempts.fail('a');
      fail(attempts, 'b', 10);
    });
    at(const Duration(minutes: 1), () {
      // A new window for `a`: now `b` is the oldest.
      fail(attempts, 'a', 10);
      for (var i = 0; i < Attempts.maxAddresses - 1; i++) {
        attempts.fail('ip-$i');
      }

      expect(attempts.isBlocked('a'), isTrue);
      expect(attempts.length, Attempts.maxAddresses);
    });
  });
}
