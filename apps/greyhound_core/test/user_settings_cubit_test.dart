// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';

import 'helpers/memory_storage.dart';
import 'helpers/test_config.dart';

void main() {
  group('UserSettingsCubit', () {
    test('restores every setting from the previous session', () {
      final storage = MemoryStorage();
      UserSettingsCubit(storage: storage)
        ..setName('Ada')
        ..setColor(kAvatarPalette.last)
        ..setThemeMode(ThemeMode.dark)
        ..setLanguage(AppLanguage.italian)
        ..setShowLineNumbers(value: true)
        ..setWordWrap(value: false)
        ..setShowPlaceholder(value: false)
        ..recordRoomOpened('abc123');

      // A fresh cubit over the same storage is what a relaunch looks like.
      final restored = UserSettingsCubit(storage: storage).state;
      expect(restored.name, 'Ada');
      expect(restored.color, kAvatarPalette.last);
      expect(restored.themeMode, ThemeMode.dark);
      expect(restored.language, AppLanguage.italian);
      expect(restored.showLineNumbers, isTrue);
      expect(restored.wordWrap, isFalse);
      expect(restored.showPlaceholder, isFalse);
      expect(restored.recentRooms.map((room) => room.roomId), ['abc123']);
    });

    test('falls back per field on a payload it does not recognize', () {
      final cubit = UserSettingsCubit(
        storage: MemoryStorage({
          // Written by a build that stored the theme by index, a color as the
          // string it used to be, a language this one does not speak, and
          // knew nothing of the editor options.
          'UserSettings': {
            'name': 'Ada',
            'color': '#ff0000',
            'themeMode': 1,
            'language': 'esperanto',
            'wordWrap': 'yes',
            'showPlaceholder': 'no',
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

      expect(cubit.state.name, 'Ada');
      expect(cubit.state.color, isIn(kAvatarPalette));
      expect(cubit.state.themeMode, ThemeMode.system);
      expect(cubit.state.language, AppLanguage.system);
      expect(cubit.state.showLineNumbers, isFalse);
      expect(cubit.state.wordWrap, isTrue);
      expect(cubit.state.showPlaceholder, isTrue);
      expect(cubit.state.recentRooms.map((room) => room.roomId), ['kept']);
    });

    test('stores under the settings key of the app', () async {
      await useOtherConfig();
      final storage = MemoryStorage();
      UserSettingsCubit(storage: storage).setName('Ada');

      expect(storage.read('UserSettings'), isNull);
      expect(storage.read('OtherUserSettings'), containsPair('name', 'Ada'));
    });

    test('drops a recentRooms payload it cannot read at all', () {
      final cubit = UserSettingsCubit(
        storage: MemoryStorage({
          'UserSettings': {'recentRooms': 'abc123'},
        }),
      );

      expect(cubit.state.recentRooms, isEmpty);
    });

    test('displayName stands in for a name the user never typed', () {
      final cubit = UserSettingsCubit(storage: MemoryStorage());
      expect(cubit.state.displayName, kDefaultUserName);

      cubit.setName('  ');
      expect(cubit.state.displayName, kDefaultUserName);

      cubit.setName('Ada');
      expect(cubit.state.displayName, 'Ada');
    });

    test('recordRoomOpened lists the newest room first', () {
      final cubit = UserSettingsCubit(storage: MemoryStorage())
        ..recordRoomOpened('first')
        ..recordRoomOpened('second');

      expect(cubit.state.recentRooms.map((room) => room.roomId), [
        'second',
        'first',
      ]);
    });

    test('recordRoomOpened moves a room back to the front, once', () {
      final cubit = UserSettingsCubit(storage: MemoryStorage())
        ..recordRoomOpened('first')
        ..recordRoomOpened('second')
        ..recordRoomOpened('first');

      expect(cubit.state.recentRooms.map((room) => room.roomId), [
        'first',
        'second',
      ]);
    });

    test('recordRoomOpened keeps every room', () {
      final storage = MemoryStorage();
      final cubit = UserSettingsCubit(storage: storage);
      for (var i = 0; i < 5; i++) {
        cubit.recordRoomOpened('room$i');
      }

      final restored = UserSettingsCubit(storage: storage).state;
      expect(restored.recentRooms.map((room) => room.roomId), [
        'room4',
        'room3',
        'room2',
        'room1',
        'room0',
      ]);
    });

    // The JSON of the versions that kept three rooms.
    test('restores the rooms saved by a previous version', () {
      final cubit = UserSettingsCubit(
        storage: MemoryStorage({
          'UserSettings': {
            'name': 'Ada',
            'recentRooms': <Object>[
              {'roomId': 'abc123', 'openedAt': 3000},
              {'roomId': 'def456', 'openedAt': 2000},
              {'roomId': 'ghi789', 'openedAt': 1000},
            ],
          },
        }),
      )..recordRoomOpened('newroom');

      expect(cubit.state.recentRooms.map((room) => room.roomId), [
        'newroom',
        'abc123',
        'def456',
        'ghi789',
      ]);
    });

    test('forgetRoom removes one room', () {
      final cubit = UserSettingsCubit(storage: MemoryStorage())
        ..recordRoomOpened('first')
        ..recordRoomOpened('second')
        ..forgetRoom('first');

      expect(cubit.state.recentRooms.map((room) => room.roomId), ['second']);
    });
  });
}
