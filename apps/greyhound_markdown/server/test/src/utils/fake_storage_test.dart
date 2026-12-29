// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:test/test.dart';

import 'fake_storage.dart';

void main() {
  late FakeStorage storage;

  setUp(() => storage = FakeStorage());

  test('lists a prefix in key order, up to the limit', () {
    storage
      ..put('log:2', 'b')
      ..put('meta', 'm')
      ..put('log:3', 'c')
      ..put('log:1', 'a');

    expect(storage.list(prefix: 'log:').keys, ['log:1', 'log:2', 'log:3']);
    expect(storage.list(prefix: 'log:', limit: 2), {
      'log:1': 'a',
      'log:2': 'b',
    });
  });

  test('rolls a transaction back when its body throws', () {
    storage
      ..put('kept', 'old')
      ..put('deleted', 'old');

    expect(
      () => storage.transaction<void>(() {
        storage
          ..put('kept', 'new')
          ..put('added', 'new')
          ..delete('deleted');
        throw StateError('broken');
      }),
      throwsStateError,
    );

    expect(storage.content, {'kept': 'old', 'deleted': 'old'});
  });

  test('shares no map with the caller', () {
    final written = <String, num>{'seq': 1};
    storage.put('meta', written);
    written['seq'] = 2;
    (storage.get('meta')! as Map<String, num>)['seq'] = 3;
    (storage.list(prefix: 'meta')['meta']! as Map<String, num>)['seq'] = 4;

    expect(storage.get('meta'), {'seq': 1});
  });

  test('refuses a value that the real storage does not hold', () {
    expect(() => storage.put('a', 1), throwsArgumentError);
  });

  test('records the keys it reads', () {
    storage
      ..put('log:1', 'a')
      ..put('log:2', 'b')
      ..get('missing')
      ..list(prefix: 'log:', limit: 1);

    expect(storage.readKeys, ['missing', 'log:1']);
    expect(storage.logKeysRead, 1);
  });
}
