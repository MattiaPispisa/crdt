// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/src/delta/handler_update.dart';
import 'package:crdt_lf/src/handler/pn_counter/value.dart';

/// How a PN-counter's value moved: by [units], in the counter's scale.
final class PNCounterDelta implements ComposableDelta<PNCounterDelta> {
  /// The counter moved by [units]; negative for a decrement.
  const PNCounterDelta({required this.units});

  /// How many units the value moved by.
  final int units;

  @override
  bool get isEmpty => units == 0;

  /// Whether this delta moves something.
  bool get isNotEmpty => !isEmpty;

  /// The delta that has the same effect as this one followed by [next]: the
  /// sum of the two.
  @override
  PNCounterDelta compose(PNCounterDelta next) =>
      PNCounterDelta(units: units + next.units);

  /// [base] moved by [units], in the scale of [base].
  PNCounterValue apply(PNCounterValue base) =>
      PNCounterValue(base.units + units, base.scale);

  @override
  bool operator ==(Object other) =>
      other is PNCounterDelta && other.units == units;

  @override
  int get hashCode => Object.hash(PNCounterDelta, units);

  @override
  String toString() => 'PNCounterDelta($units)';
}
