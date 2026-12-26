// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:hive/hive.dart';

import 'helpers/fake_rooms.dart';
import 'helpers/memory_storage.dart';
import 'helpers/test_config.dart';

List<String> _recentOf(RoomsCubit cubit) => [
  for (final room in cubit.state.recent) room.id,
];

List<String> _idsOf(RoomsCubit cubit) => [
  for (final room in cubit.state.rooms) room.id,
];

void main() {
  group('RoomsCubit recent rooms', () {
    test('lists the room opened last first, each room once', () {
      final cubit = RoomsCubit(storage: MemoryStorage())
        ..markOpened('first')
        ..markOpened('second')
        ..markOpened('first');

      expect(_recentOf(cubit), ['first', 'second']);
    });

    test('restores every room from the previous session', () {
      final storage = MemoryStorage();
      final cubit = RoomsCubit(storage: storage);
      for (var i = 0; i < 5; i++) {
        cubit.markOpened('room$i');
      }

      expect(_recentOf(RoomsCubit(storage: storage)), [
        'room4',
        'room3',
        'room2',
        'room1',
        'room0',
      ]);
    });

    test('stores under a key of the app', () async {
      await useOtherConfig();
      final storage = MemoryStorage();
      RoomsCubit(storage: storage).markOpened('abc123');

      expect(storage.read('OtherUserSettings.rooms'), isNotNull);
      expect(storage.read('OtherUserSettings'), isNull);
      expect(storage.read('UserSettings.rooms'), isNull);
    });

    test('skips what it cannot read', () {
      final cubit = RoomsCubit(
        storage: MemoryStorage({
          'UserSettings.rooms': {
            'recentRooms': <Object>[
              {'roomId': 'kept', 'openedAt': 1000},
              // An id no route would accept, a timestamp that is not a
              // number, and an entry that is not a room at all.
              {'roomId': 'NOT AN ID', 'openedAt': 2000},
              {'roomId': 'later', 'openedAt': 'yesterday'},
              'garbage',
            ],
          },
        }),
      );

      expect(_recentOf(cubit), ['kept']);
    });

    test('takes once the rooms an older version saved in the settings', () {
      final storage = MemoryStorage({
        'UserSettings': {
          'name': 'Ada',
          'recentRooms': <Object>[
            {'roomId': 'abc123', 'openedAt': 2000},
            {'roomId': 'def456', 'openedAt': 1000},
          ],
        },
      });

      final migrated = RoomsCubit(storage: storage);
      expect(_recentOf(migrated), ['abc123', 'def456']);
      expect(
        migrated.state.rooms.first.openedAt,
        DateTime.fromMillisecondsSinceEpoch(2000, isUtc: true),
      );

      // The settings drop them, and the next session still has them.
      expect(UserSettingsCubit(storage: storage).state.name, 'Ada');
      expect(storage.read('UserSettings'), isNot(contains('recentRooms')));
      expect(_recentOf(RoomsCubit(storage: storage)), ['abc123', 'def456']);
    });
  });

  group('RoomsCubit storage', () {
    test('lists the stored rooms after the recent ones', () async {
      await useFakeRooms(['zeta', 'abc123', 'opened', 'NOT AN ID']);
      final cubit = RoomsCubit(storage: MemoryStorage())
        ..markOpened('opened')
        ..markOpened('elsewhere');

      await cubit.loadStored();

      expect(_idsOf(cubit), ['elsewhere', 'opened', 'abc123', 'zeta']);
      expect(_recentOf(cubit), ['elsewhere', 'opened']);
    });

    test('deletes a document from the storage of the app', () async {
      final folder = Directory.systemTemp.createTempSync('greyhound_rooms');
      addTearDown(() => folder.deleteSync(recursive: true));
      Hive.init(folder.path);
      CRDTHive.initialize();
      addTearDown(CRDTHive.closeAllBoxes);
      await useOtherConfig(onDisk: true);
      final writer = await getIt<GreyhoundConfig>().openRoomStorage();
      final room = await writer.openDocument('abc123');
      CRDTFugueTextHandler(room.document, 'content').insert(0, 'hello');
      await room.persistence.dispose();
      room.document.dispose();
      await room.persistence.storage.close();
      await writer.close();
      final cubit = RoomsCubit(storage: MemoryStorage());

      await cubit.loadStored();
      expect(_idsOf(cubit), ['abc123']);

      expect(await cubit.delete('abc123'), isTrue);

      expect(cubit.state.rooms, isEmpty);
      final reader = await getIt<GreyhoundConfig>().openRoomStorage();
      expect(await reader.documentIds, isEmpty);
      await reader.close();
    });

    test('closes the storage after the last pending deletion', () async {
      final storage = await useFakeRooms(['first', 'second']);
      final cubit = RoomsCubit(storage: MemoryStorage());
      await cubit.loadStored();
      final closes = storage.closes;
      final first = storage.block('first');
      final second = storage.block('second');

      final deletions = [cubit.delete('first'), cubit.delete('second')];
      expect(cubit.state.deletionOf('first'), RoomDeletion.running);

      first.complete();
      await deletions.first;
      expect(storage.closes, closes);
      expect(_idsOf(cubit), ['second']);

      second.complete();
      await deletions.last;
      expect(storage.closes, closes + 1);
    });

    test('deletes a room once however often it is asked', () async {
      final storage = await useFakeRooms(['abc123']);
      final cubit = RoomsCubit(storage: MemoryStorage());

      await Future.wait([cubit.delete('abc123'), cubit.delete('abc123')]);

      expect(storage.hooked, ['abc123']);
    });

    test('waits for a room that is still closing', () async {
      final storage = await useFakeRooms(['abc123']);
      final cubit = RoomsCubit(storage: MemoryStorage());
      final closing = Completer<void>();
      cubit.trackClosing('abc123', closing.future);

      final deleted = cubit.delete('abc123');
      await pumpEventQueue();
      expect(storage.ids, {'abc123'});

      closing.complete();
      await deleted;
      expect(storage.ids, isEmpty);
    });

    test('a pending deletion outlives a reload and a late opening', () async {
      final storage = await useFakeRooms(['abc123']);
      final blocked = storage.block('abc123');
      final cubit = RoomsCubit(storage: MemoryStorage());
      await cubit.loadStored();
      final deleted = cubit.delete('abc123');

      await cubit.loadStored();
      cubit.markOpened('abc123');
      expect(cubit.state.deletionOf('abc123'), RoomDeletion.running);

      blocked.complete();
      expect(await deleted, isTrue);
      expect(cubit.state.rooms, isEmpty);
    });

    test('a deletion ends quietly after the cubit is closed', () async {
      final storage = await useFakeRooms(['abc123']);
      final blocked = storage.block('abc123');
      final cubit = RoomsCubit(storage: MemoryStorage());
      final deleted = cubit.delete('abc123');

      await cubit.close();
      blocked.complete();

      expect(await deleted, isTrue);
      expect(storage.ids, isEmpty);
    });
  });
}
