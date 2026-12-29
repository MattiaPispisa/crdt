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
    test('backs off with its own defaults', () {
      Duration delay(Random random) =>
          RelayProtocol.reconnectDelay(0, random: random);

      const base = RelayProtocol.reconnectBaseDelay;
      expect(delay(const _EdgeRandom.lowest()), base);
      expect(
        delay(const _EdgeRandom.highest()),
        base + RelayProtocol.reconnectJitter,
      );
    });

    test('takes the delays and the jitter it is given', () {
      Duration delay({required int maxMs}) => RelayProtocol.reconnectDelay(
            1,
            baseDelay: const Duration(milliseconds: 100),
            maxDelay: Duration(milliseconds: maxMs),
            jitter: const Duration(milliseconds: 10),
            random: const _EdgeRandom.highest(),
          );

      expect(delay(maxMs: 1000), const Duration(milliseconds: 210));
      expect(delay(maxMs: 150), const Duration(milliseconds: 160));
    });
  });
}
