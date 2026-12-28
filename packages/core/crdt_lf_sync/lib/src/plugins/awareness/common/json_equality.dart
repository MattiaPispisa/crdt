// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:meta/meta.dart';

/// Whether [a] and [b] hold the same JSON data, map keys in any order.
@internal
bool jsonEquals(Object? a, Object? b) {
  if (a is Map) {
    return b is Map &&
        a.length == b.length &&
        a.entries.every(
          (entry) =>
              b.containsKey(entry.key) && jsonEquals(entry.value, b[entry.key]),
        );
  }
  if (a is List) {
    if (b is! List || a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (!jsonEquals(a[i], b[i])) {
        return false;
      }
    }
    return true;
  }
  return a == b;
}

/// A hash code that agrees with [jsonEquals].
@internal
int jsonHash(Object? value) {
  if (value is Map) {
    return Object.hashAllUnordered(
      value.entries.map(
        (entry) => Object.hash(entry.key, jsonHash(entry.value)),
      ),
    );
  }
  if (value is List) {
    return Object.hashAll(value.map(jsonHash));
  }
  return value.hashCode;
}
