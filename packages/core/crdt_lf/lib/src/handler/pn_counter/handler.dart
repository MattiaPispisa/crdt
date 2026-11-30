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
/// web build holds exactly. Past it, peers on the web can diverge.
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
  }) : assert(scale >= 0, 'scale must not be negative');

  final String _id;

  /// The number of decimal digits of one unit: [value] is units × 10^-scale.
  ///
  /// It does not travel on the wire, so every peer opens the counter with the
  /// same scale. Always zero or more.
  final int scale;

  /// The first kind past the four conventional ones: an add is none of them.
  static const int _addKind = 4;

  /// The largest whole number a web build holds exactly (2^53 − 1).
  static const int _maxSafeUnits = 9007199254740991;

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
  void increment([int units = 1]) {
    assert(
      units.abs() <= _maxSafeUnits && (_units() + units).abs() <= _maxSafeUnits,
      'A PN-counter holds at most ±$_maxSafeUnits units',
    );
    doc.registerOperation(
      _PNCounterAddOperation.fromHandler(this, units: units),
    );
  }

  /// Subtracts [units] from the counter.
  void decrement([int units = 1]) => increment(-units);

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
    if (accumulator is _PNCounterAddOperation &&
        current is _PNCounterAddOperation) {
      return _PNCounterAddOperation.fromHandler(
        this,
        units: accumulator.units + current.units,
      );
    }
    return null;
  }

  /// An increment is undone by the opposite increment, so every step can be
  /// undone, whatever the other peers wrote since.
  @override
  bool get invertible => true;

  @override
  List<Operation> invert(Operation operation) {
    if (operation is! _PNCounterAddOperation) {
      return const [];
    }
    return [_PNCounterAddOperation.fromHandler(this, units: -operation.units)];
  }

  /// {@macro generic_handler_spec}
  ///
  /// Every counter of this kind uses [scale].
  static HandlerSpec<CRDTPNCounterHandler> spec(
    String type, {
    int scale = 0,
  }) =>
      HandlerSpec<CRDTPNCounterHandler>(
        type,
        (doc, id) => CRDTPNCounterHandler(
          doc,
          id,
          handlerType: type,
          scale: scale,
        ),
        formats: _formats,
      );

  /// What this build reads for this handler type.
  static const HandlerFormats _formats = HandlerFormats(
    operationKinds: {_addKind},
    blobVersions: BlobVersionRange.single(_blobVersion),
  );

  /// The version of the snapshot blob this build writes and reads.
  ///
  /// Layout: `version: u8`, then the units as a signed number (see
  /// `_writeSigned`).
  static const int _blobVersion = 1;

  @override
  int get snapshotBlobVersion => _blobVersion;

  @override
  Uint8List getSnapshotState() {
    final out = snapshotHeader();
    _writeSigned(_units(), out);
    return out.toBytes();
  }

  int _initialUnits() {
    final snapshot = lastSnapshot();
    if (snapshot == null) {
      return 0;
    }
    final offset = readSnapshotHeader(snapshot).offset;
    return _readSigned(snapshot, offset, 'PN-counter snapshot');
  }

  @override
  PNCounterValue applyDelta(PNCounterValue base, PNCounterDelta delta) =>
      delta.apply(base);

  /// Returns a string representation of this counter.
  @override
  String toString() => 'CRDTPNCounterHandler($_id, $value)';
}
