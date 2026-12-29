// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// A value is a [String] or a `Map<String, num>`.
abstract interface class KeyValueStorage {
  Object? get(String key);

  void put(String key, Object value);

  void delete(String key);

  Map<String, Object> list({required String prefix, int? limit});

  T transaction<T>(T Function() body);
}
