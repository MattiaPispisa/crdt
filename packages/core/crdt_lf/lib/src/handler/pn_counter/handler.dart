// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';

part 'operation.dart';

/// # CRDT PN-Counter
///
/// ## Description
/// A number that peers increment and decrement at the same time. The value is
/// a whole number of units in a fixed [scale]: `1250` units in scale `2` is
/// `12.50`.
///
/// There is no set and no reset, and no bound is enforced: a decrement may
/// take the value below zero.
///
/// More detail about the PN-Counter can be found in
/// [this paper](https://inria.hal.science/inria-00555588/en/).
///
/// ## Convergence
/// Every increment and decrement counts once, so concurrent ones all survive:
/// `+10` on one peer and `+4` on another merge to `+14`. The value is the same
/// whatever order the changes arrive in.
///
/// The value stays exact up to ±2^53 − 1 units, the largest whole number a
/// web build holds exactly. Past it, the value is no longer exact, and peers
/// can diverge.
///
/// ## Example
/// ```dart
/// final doc = CRDTDocument();
/// final total = CRDTPNCounterHandler(
///   doc,
///   'total',
///   handlerType: 'cart.total',
///   scale: 2,
/// );
/// total
///   ..increment(1250)
///   ..decrement(300);
/// print(total.value); // 9.50
/// print(total.value.toDouble()); // 9.5
/// ```
base class CRDTPNCounterHandler extends Handler<int>
    with DeltaProvider<PNCounterValue, PNCounterDelta> {
  /// Creates a counter with the given document and ID.
  ///
  /// [handlerType] names the **kind** of handler this is.
  /// {@macro handler_type_tag}
  CRDTPNCounterHandler(
    BaseCRDTDocument doc,
    String id, {
    required String handlerType,
    int scale = 0,
  }) : this._fromSpec(
          doc,
          id,
          spec: spec(handlerType, scale: scale),
          scale: scale,
        );

  CRDTPNCounterHandler._fromSpec(
    super.doc,
    this._id, {
    required super.spec,
    required this.scale,
  });

  final String _id;

  /// The number of decimal digits of one unit: [value] is units × 10^-scale.
  ///
  /// Every change and snapshot carries it, and a read of one written in
  /// another scale throws. A sync server refuses a client that cannot read the
  /// scale its document holds; see
  /// [Versions and compatibility](https://mattiapispisa.it/crdt/docs/connectors/sync/compatibility)
  /// for what that check leaves out.
  final int scale;

  /// The largest [scale] a counter takes: one whole unit, 10^15 units, is
  /// still exact on the web.
  static const int maxScale = 15;

  /// The first kind past the four conventional ones: an add is none of them.
  static const int _firstAddKind = 4;

  // The scale picks the kind, so two scales are two formats to the handshake.
  static int _addKindFor(int scale) => _firstAddKind + scale;

  int get _addKind => _addKindFor(scale);

  @override
  String get id => _id;

  late final OperationType _addType = OperationType.custom(
    this,
    kind: _addKind,
    name: 'increment',
  );

  @override
  late final OperationDecoders operationDecoders = {
    _addKind: (body) => _PNCounterAddOperation.fromBodyBytes(this, body),
  };

  /// Adds [units] to the counter; a negative [units] subtracts.
  ///
  /// Consecutive increments inside a [CRDTDocument.runInTransaction] are
  /// stored as one.
  ///
  /// Throws a [RangeError] when [units] is past ±2^53 − 1.
  void increment([int units = 1]) => _add(_checkUnits(units));

  /// Subtracts [units] from the counter; a negative [units] adds.
  ///
  /// Throws a [RangeError] when [units] is past ±2^53 − 1.
  void decrement([int units = 1]) => _add(-_checkUnits(units));

  static int _checkUnits(int units) => RangeError.checkValueInInterval(
        units,
        -_maxSafeUnits,
        _maxSafeUnits,
        'units',
      );

  void _add(int units) {
    doc.registerOperation(
      _PNCounterAddOperation.fromHandler(this, units: units),
    );
  }

  /// The sum of every increment and decrement, in [scale]; zero before any.
  @override
  PNCounterValue get value => PNCounterValue(_units(), scale);

  int _units() {
    final cached = cachedState;
    if (cached != null) {
      return cached;
    }
    var total = _initialUnits();
    for (final operation in operations()) {
      if (operation is _PNCounterAddOperation) {
        total += operation.units;
      }
    }
    updateCachedState(total);
    return total;
  }

  @override
  bool get stateIsOrderIndependent => true;

  @override
  int? incrementCachedState({
    required Operation operation,
    required int state,
    DeltaSink<Object?>? sink,
  }) {
    if (operation is! _PNCounterAddOperation) {
      return state;
    }
    sink?.add(PNCounterDelta(units: operation.units));
    return state + operation.units;
  }

  @override
  Operation? compound(Operation accumulator, Operation current) {
    if (accumulator is! _PNCounterAddOperation ||
        current is! _PNCounterAddOperation) {
      return null;
    }
    final units = accumulator.units + current.units;
    // An add past the safe range is refused when decoded: keep the two apart.
    if (!_isSafeUnits(units)) {
      return null;
    }
    return _PNCounterAddOperation.fromHandler(this, units: units);
  }

  /// An increment is undone by the opposite increment, so every step can be
  /// undone, whatever the other peers wrote since.
  @override
  bool get invertible => true;

  @override
  List<Operation> invert(Operation operation) {
    if (operation is! _PNCounterAddOperation || operation.units == 0) {
      return const [];
    }
    return [_PNCounterAddOperation.fromHandler(this, units: -operation.units)];
  }

  /// {@macro generic_handler_spec}
  ///
  /// Every counter of this kind uses [scale], from 0 to [maxScale]. A tag
  /// holds one scale: a counter in another scale needs another `type`.
  ///
  /// Throws a [RangeError] when [scale] is outside that range.
  static HandlerSpec<CRDTPNCounterHandler> spec(
    String type, {
    int scale = 0,
  }) {
    RangeError.checkValueInInterval(scale, 0, maxScale, 'scale');
    // The builder hands every counter this spec, instead of making its own.
    late final HandlerSpec<CRDTPNCounterHandler> built;
    return built = HandlerSpec<CRDTPNCounterHandler>(
      type,
      (doc, id) => CRDTPNCounterHandler._fromSpec(
        doc,
        id,
        spec: built,
        scale: scale,
      ),
      formats: HandlerFormats(
        operationKinds: {_addKindFor(scale)},
        blobVersions: const BlobVersionRange.single(_blobVersion),
      ),
    );
  }

  /// The version of the snapshot blob this build writes and reads.
  ///
  /// Layout: `version: u8`, `scale: u8`, then the units as a signed number
  /// (see `_writeSigned`).
  static const int _blobVersion = 1;

  @override
  int get snapshotBlobVersion => _blobVersion;

  @override
  Uint8List getSnapshotState() {
    final out = snapshotHeader()..addByte(scale);
    _writeSigned(_units(), out);
    return out.toBytes();
  }

  int _initialUnits() {
    final snapshot = lastSnapshot();
    if (snapshot == null) {
      return 0;
    }
    final offset = readSnapshotHeader(snapshot).offset;
    if (offset >= snapshot.length) {
      throw const FormatException('Truncated PN-counter snapshot');
    }
    final written = snapshot[offset];
    if (written != scale) {
      throw FormatException(
        'PN-counter snapshot in scale $written, counter in scale $scale',
      );
    }
    return _readSigned(snapshot, offset + 1, 'PN-counter snapshot');
  }

  @override
  PNCounterValue applyDelta(PNCounterValue base, PNCounterDelta delta) =>
      delta.apply(base);

  /// Returns a string representation of this counter.
  @override
  String toString() => 'CRDTPNCounterHandler($_id, $value)';
}
