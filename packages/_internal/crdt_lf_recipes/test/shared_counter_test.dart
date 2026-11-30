// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_recipes/shared_counter/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('both peers keep every increment of the other', () {
    final (alice, bob) = mergeCartTotals();

    expect(alice, const PNCounterValue(1500, 2));
    expect(bob, alice);
  });
}
