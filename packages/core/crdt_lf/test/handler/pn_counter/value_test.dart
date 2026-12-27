// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:test/test.dart';

void main() {
  group('PNCounterValue', () {
    test('toDouble moves the point by the scale', () {
      expect(const PNCounterValue(1250, 2).toDouble(), 12.5);
      expect(const PNCounterValue(-5, 3).toDouble(), -0.005);
      expect(const PNCounterValue(7, 0).toDouble(), 7);
      expect(const PNCounterValue(1, 19).toDouble(), closeTo(1e-19, 1e-30));
    });

    test('toString writes every digit of the scale', () {
      expect(const PNCounterValue(1250, 2).toString(), '12.50');
      expect(const PNCounterValue(-5, 2).toString(), '-0.05');
      expect(const PNCounterValue(0, 1).toString(), '0.0');
      expect(const PNCounterValue(-42, 0).toString(), '-42');
    });

    test('refuses a negative scale', () {
      expect(() => PNCounterValue(5, -1), throwsA(isA<AssertionError>()));
    });

    test('equal units in another scale are another value', () {
      expect(const PNCounterValue(1, 0), isNot(const PNCounterValue(1, 1)));
      expect(
        const PNCounterValue(3, 1).hashCode,
        const PNCounterValue(3, 1).hashCode,
      );
    });
  });
}
