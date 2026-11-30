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
    return _PNCounterAddOperation.fromHandler(
      handler,
      units: _readSigned(body, 0, 'PN-counter add'),
    );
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

/// Writes [value] as a sign byte (`1` when negative), then the magnitude as a
/// uvarint.
void _writeSigned(int value, BytesBuilder out) {
  // `UVarint` refuses negative numbers, and a counter moves both ways.
  out.addByte(value < 0 ? 1 : 0);
  UVarint.write(value.abs(), out);
}

/// Reads a number [_writeSigned] wrote at [offset] of [bytes].
///
/// Throws a [FormatException] naming [what] when [bytes] ends too early.
int _readSigned(
  Uint8List bytes,
  int offset,
  String what,
) {
  if (offset >= bytes.length) {
    throw FormatException('Truncated $what');
  }
  final negative = bytes[offset] != 0;
  final magnitude = UVarint.read(bytes, offset: offset + 1).value;
  return negative ? -magnitude : magnitude;
}
