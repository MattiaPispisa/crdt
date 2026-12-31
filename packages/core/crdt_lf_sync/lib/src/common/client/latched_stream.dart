// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:meta/meta.dart';

/// The latest value of something, and a broadcast stream of its values.
@internal
class LatchedStream<T extends Object> {
  /// Starts at [value], with nothing emitted.
  LatchedStream([this._value]) : _values = StreamController<T>.broadcast();

  final StreamController<T> _values;
  T? _value;

  /// The latest value; `null` while there has been none.
  T? get value => _value;

  /// The values added from now on.
  Stream<T> get stream => _values.stream;

  /// Latches [value], then emits it. After [close] it only latches it.
  void add(T value) {
    _value = value;
    if (!_values.isClosed) {
      _values.add(value);
    }
  }

  /// [add]s [value] when it differs from the latest one.
  void addIfChanged(T value) {
    if (value != _value) {
      add(value);
    }
  }

  /// Ends [stream].
  Future<void> close() => _values.close();
}
