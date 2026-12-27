// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:test/test.dart';

void main() {
  group('PNCounterDelta', () {
    test('apply adds its units and keeps the scale', () {
      expect(
        const PNCounterDelta(units: -3).apply(const PNCounterValue(10, 2)),
        const PNCounterValue(7, 2),
      );
    });

    test('compose adds the units', () {
      expect(
        const PNCounterDelta(units: 4).compose(const PNCounterDelta(units: -1)),
        const PNCounterDelta(units: 3),
      );
    });

    test('a delta of zero units is empty', () {
      expect(const PNCounterDelta(units: 0).isEmpty, isTrue);
      expect(const PNCounterDelta(units: 2).isNotEmpty, isTrue);
    });
  });
}
