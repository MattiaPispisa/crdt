// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_worker/greyhound_worker.dart';

class FakeStorage implements KeyValueStorage {
  FakeStorage([Map<String, Object> content = const {}])
      : _content = {
          for (final MapEntry(:key, :value) in content.entries)
            key: _copy(value),
        },
        readKeys = [];

  Map<String, Object> _content;

  /// Every key read, missing ones included.
  final List<String> readKeys;

  /// Called before each put and delete: a throw makes it fail.
  void Function(String key)? beforeWrite;

  Map<String, Object> get content => {
        for (final key in _content.keys.toList()..sort())
          key: _copy(_content[key]!),
      };

  int get logKeysRead => readKeys.where((key) => key.startsWith('log:')).length;

  @override
  Object? get(String key) {
    readKeys.add(key);
    final value = _content[key];
    return value == null ? null : _copy(value);
  }

  @override
  void put(String key, Object value) {
    beforeWrite?.call(key);
    _content[key] = _copy(value);
  }

  @override
  void delete(String key) {
    beforeWrite?.call(key);
    _content.remove(key);
  }

  @override
  Map<String, Object> list({required String prefix, int? limit}) {
    final keys = _content.keys.where((key) => key.startsWith(prefix)).toList()
      ..sort();
    final listed = keys.take(limit ?? keys.length).toList();
    readKeys.addAll(listed);
    return {for (final key in listed) key: _copy(_content[key]!)};
  }

  @override
  T transaction<T>(T Function() body) {
    final before = {..._content};
    try {
      return body();
    } catch (_) {
      _content = before;
      rethrow;
    }
  }

  static Object _copy(Object value) => switch (value) {
        String() => value,
        Map<String, num>() => {...value},
        _ => throw ArgumentError.value(value, 'value'),
      };
}
