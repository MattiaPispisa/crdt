// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// The storage of one room.
///
/// A value is a [String] or a `Map<String, num>`.
abstract interface class KeyValueStorage {
  /// The value of [key]; `null` when there is none.
  Object? get(String key);

  /// Writes [value] under [key].
  void put(String key, Object value);

  /// Removes [key].
  void delete(String key);

  /// The entries whose key starts with [prefix], in key order.
  ///
  /// [limit] caps their number; `null` for no cap.
  Map<String, Object> list({required String prefix, int? limit});

  /// Runs [body], and drops its writes when it throws.
  T transaction<T>(T Function() body);
}
