// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

part of 'handler.dart';

/// Adds [units] to a counter. The counter's only operation kind: a decrement
/// is an add of negative units.
class _PNCounterAddOperation extends Operation {
  _PNCounterAddOperation({
    required this.units,
    required super.id,
    required super.type,
  });

  factory _PNCounterAddOperation.fromHandler(
    CRDTPNCounterHandler handler, {
    required int units,
  }) {
    return _PNCounterAddOperation(
      id: handler.id,
      type: handler._addType,
      units: units,
    );
  }

  factory _PNCounterAddOperation.fromBodyBytes(
    CRDTPNCounterHandler handler,
    Uint8List body,
  ) {
    final units = _readSigned(body, 0, 'PN-counter add');
    if (!_isSafeUnits(units)) {
      throw const FormatException('PN-counter add out of the safe range');
    }
    return _PNCounterAddOperation.fromHandler(handler, units: units);
  }

  final int units;

  @override
  Uint8List toBodyBytes() {
    final out = BytesBuilder(copy: false);
    _writeSigned(units, out);
    return out.toBytes();
  }

  @override
  Map<String, dynamic> toPayload() => {
        ...super.toPayload(),
        'units': units,
      };
}

/// The largest whole number a web build holds exactly (2^53 − 1).
const int _maxSafeUnits = 9007199254740991;

bool _isSafeUnits(int units) =>
    units >= -_maxSafeUnits && units <= _maxSafeUnits;

/// The longest magnitude a VM `int` holds without wrapping: 9 × 7 = 63 bits.
const int _maxMagnitudeBytes = 9;

/// Writes [value] as a sign byte (`1` when negative), then the magnitude as a
/// uvarint.
void _writeSigned(int value, BytesBuilder out) {
  // `UVarint` refuses negative numbers, and a counter moves both ways.
  out.addByte(value < 0 ? 1 : 0);
  UVarint.write(value.abs(), out);
}

/// Reads the number [_writeSigned] wrote at [offset] of [bytes], which must
/// end there.
///
/// Throws a [FormatException] naming [what] when the bytes hold anything
/// else.
int _readSigned(
  Uint8List bytes,
  int offset,
  String what,
) {
  if (offset >= bytes.length) {
    throw FormatException('Truncated $what');
  }
  final sign = bytes[offset];
  final magnitude = UVarint.read(bytes, offset: offset + 1);
  if (sign > 1 || (sign == 1 && magnitude.value == 0)) {
    throw FormatException('Bad sign in $what');
  }
  if (magnitude.nextOffset - offset - 1 > _maxMagnitudeBytes) {
    throw FormatException('$what out of range');
  }
  if (magnitude.nextOffset != bytes.length) {
    throw FormatException('Trailing bytes after $what');
  }
  return sign == 1 ? -magnitude.value : magnitude.value;
}
