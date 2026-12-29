// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/plugins/awareness/common/json_equality.dart';
import 'package:test/test.dart';

void main() {
  Map<String, dynamic> value() => {
        'name': 'Ada',
        'seen': null,
        'cursor': {
          'lines': [
            1,
            {'column': 2},
          ],
        },
      };

  group('jsonEquals', () {
    void expectSame(Object? a, Object? b) {
      expect(jsonEquals(a, b), isTrue);
      expect(jsonEquals(b, a), isTrue);
      expect(jsonHash(a), jsonHash(b));
    }

    void expectDifferent(Object? a, Object? b) {
      expect(jsonEquals(a, b), isFalse);
      expect(jsonEquals(b, a), isFalse);
    }

    test('compares maps and lists by content, keys in any order', () {
      expectSame(value(), value());
      expectSame({'a': 1, 'b': 2}, {'b': 2, 'a': 1});
    });

    test('takes 1 and 1.0 as the same number', () {
      expectSame(
        {
          'n': [1, 0],
        },
        {
          'n': [1.0, -0.0],
        },
      );
    });

    test('tells apart a different nested value', () {
      final other = value();
      (other['cursor'] as Map<String, dynamic>)['lines'] = [
        1,
        {'column': 3},
      ];

      expectDifferent(value(), other);
    });

    test('tells apart one more key or list item', () {
      expectDifferent(value(), value()..['extra'] = 1);
      expectDifferent([1], [1, 2]);
    });

    test('tells apart a null from a missing key', () {
      expectDifferent(value(), value()..remove('seen'));
      expectDifferent(
        value(),
        value()
          ..remove('seen')
          ..['gone'] = null,
      );
    });

    test('tells apart the order of a list', () {
      expectDifferent([1, 2], [2, 1]);
    });

    test('tells apart a map, a list and a plain value', () {
      expectDifferent(<String, dynamic>{}, <dynamic>[]);
      expectDifferent([1], 1);
      expectDifferent({'a': 1}, null);
    });
  });
}
