// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:math' as math;

import 'package:crdt_lf/src/handler/pn_counter/handler.dart';

/// The value of a [CRDTPNCounterHandler]: [units] × 10^-[scale], exact.
///
/// Two values are equal when both the units and the scale are equal:
/// `PNCounterValue(1, 0)` and `PNCounterValue(10, 1)` are different values.
final class PNCounterValue {
  /// Creates the value [units] × 10^-[scale].
  ///
  /// [scale] is zero or more.
  const PNCounterValue(this.units, this.scale)
      : assert(scale >= 0, 'scale must not be negative');

  /// The whole number of units.
  final int units;

  /// The number of decimal digits of one unit.
  final int scale;

  /// The value as a [double]: [units] / 10^[scale].
  ///
  /// It can lose precision: keep [units] and [scale] for exact arithmetic.
  double toDouble() => units / math.pow(10.0, scale);

  @override
  bool operator ==(Object other) =>
      other is PNCounterValue && other.units == units && other.scale == scale;

  @override
  int get hashCode => Object.hash(units, scale);

  /// The value in decimal form, with [scale] digits after the point: `12.50`,
  /// `-0.05`.
  @override
  String toString() {
    if (scale == 0) {
      return '$units';
    }
    final digits = units.abs().toString().padLeft(scale + 1, '0');
    final point = digits.length - scale;
    final sign = units < 0 ? '-' : '';
    return '$sign${digits.substring(0, point)}.${digits.substring(point)}';
  }
}
