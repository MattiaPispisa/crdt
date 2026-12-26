// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:hive/hive.dart';
import 'package:ninja_greyhound_client/config.dart';
import 'package:ninja_greyhound_client/room_key_store.dart';

const _box = 'ninja_room_keys';
const _key = RoomKey(password: 'secret-word', token: 'code');

void main() {
  late RoomKeyStore store;

  setUp(() {
    final folder = Directory.systemTemp.createTempSync('ninja_keys');
    Hive.init(folder.path);
    store = RoomKeyStore();
    addTearDown(() async {
      await Hive.close();
      folder.deleteSync(recursive: true);
    });
  });

  test('keeps one key per room, in a box of its own', () async {
    // Together: one call must not close the box under another.
    await Future.wait([
      store.write('first', _key),
      store.write('second', const RoomKey(password: 'other-word', token: 'b')),
    ]);

    final read = await store.read('first');
    expect(read!.password, 'secret-word');
    expect(read.token, 'code');
    expect((await store.read('second'))!.token, 'b');
    expect(await store.read('third'), isNull);

    // Closed after each call: another tab must see the next write.
    expect(Hive.isBoxOpen(_box), isFalse);
    final box = await Hive.openBox<Object?>(_box);
    expect(box.keys, ['first', 'second']);
  });

  test('reads an entry it does not know as no key', () async {
    final box = await Hive.openBox<Object?>(_box);
    await box.putAll({
      'text': 'x',
      'half': {'password': 'secret-word'},
    });
    await box.close();

    expect(await store.read('text'), isNull);
    expect(await store.read('half'), isNull);
  });

  test('works again after a call that failed', () async {
    final box = await Hive.openBox<String>(_box);
    await expectLater(store.read('first'), throwsA(isA<HiveError>()));
    await box.close();

    await store.write('first', _key);
    expect(await store.read('first'), isNotNull);
  });

  test('deleting a room deletes its key, also twice', () async {
    final access = ninjaConfig.access!;
    await access.saveKey('abc123', _key);
    await access.saveKey('other', _key);
    expect(await access.savedKey('abc123'), isNotNull);

    await ninjaConfig.onRoomDeleted('abc123');
    await ninjaConfig.onRoomDeleted('abc123');

    expect(await access.savedKey('abc123'), isNull);
    expect(await access.savedKey('other'), isNotNull);
  });
}
