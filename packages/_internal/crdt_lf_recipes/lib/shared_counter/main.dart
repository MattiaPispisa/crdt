// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// #docregion imports
import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';

// #enddocregion imports

/// Lets two peers change one cart total offline, and returns what each reads
/// after they merge.
(PNCounterValue, PNCounterValue) mergeCartTotals() {
  // #docregion counter
  // Every peer opens the counter with this spec, so all agree on the scale.
  final cartTotal = CRDTPNCounterHandler.spec('cart.total', scale: 2);

  final alice = CRDTDocument(debugName: 'alice');
  final bob = CRDTDocument(debugName: 'bob');
  final aliceTotal = alice.handler(cartTotal, 'total');
  final bobTotal = bob.handler(cartTotal, 'total');

  // Both change the total offline. 1250 units in scale 2 is 12.50.
  aliceTotal.increment(1250);
  bobTotal
    ..increment(300)
    ..decrement(50);

  bob.importChanges(alice.exportChanges());
  alice.importChanges(bob.exportChanges());

  // Every increment counts: both read 15.00, or 15.0 as a double.
  stdout
    ..writeln(aliceTotal.value)
    ..writeln(bobTotal.value.toDouble());
  // #enddocregion counter

  final result = (aliceTotal.value, bobTotal.value);
  alice.dispose();
  bob.dispose();
  return result;
}

void main() {
  mergeCartTotals();
}
