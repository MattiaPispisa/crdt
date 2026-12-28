// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:math';

import 'package:crdt_lf_sync/relay_client.dart';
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
  group('RelayProtocol.reconnectDelay', () {
    test('doubles per attempt up to the cap', () {
      const base = Duration(milliseconds: 100);
      const max = Duration(milliseconds: 800);

      Duration delay(int attempts) => RelayProtocol.reconnectDelay(
            attempts,
            baseDelay: base,
            maxDelay: max,
            jitter: Duration.zero,
          );

      expect(delay(0), const Duration(milliseconds: 100));
      expect(delay(1), const Duration(milliseconds: 200));
      expect(delay(2), const Duration(milliseconds: 400));
      expect(delay(3), max);
      expect(delay(50), max, reason: 'huge attempt counts must not overflow');
    });

    test('adds a jitter between zero and its maximum, both included', () {
      const jitter = Duration(milliseconds: 100);

      Duration delay(Random random) =>
          RelayProtocol.reconnectDelay(0, jitter: jitter, random: random);

      const base = RelayProtocol.reconnectBaseDelay;
      expect(delay(const _EdgeRandom.lowest()), base);
      expect(delay(const _EdgeRandom.highest()), base + jitter);
    });
  });
}
