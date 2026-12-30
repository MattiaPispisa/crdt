// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:en_logger/en_logger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/config.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';

import 'helpers/fake_access.dart';
import 'helpers/memory_storage.dart';
import 'helpers/test_config.dart';

void main() {
  group('UserSettingsCubit', () {
    test('shows the cursors of the others on a first visit', () {
      final cubit = UserSettingsCubit(
        config: testConfig,
        storage: MemoryStorage(),
      );
      expect(cubit.state.showOthersCursors, isTrue);
    });

    test('restores every setting from the previous session', () {
      final storage = MemoryStorage();
      UserSettingsCubit(config: testConfig, storage: storage)
        ..setName('Ada')
        ..setColor(kAvatarPalette.last)
        ..setThemeMode(ThemeMode.dark)
        ..setLanguage(AppLanguage.italian)
        ..setShowLineNumbers(value: true)
        ..setWordWrap(value: false)
        ..setShowPlaceholder(value: false)
        ..setShowOthersCursors(value: false)
        ..setErrorReports(value: true);

      // A fresh cubit over the same storage is what a relaunch looks like.
      final restored = UserSettingsCubit(
        config: testConfig,
        storage: storage,
      ).state;
      expect(restored.name, 'Ada');
      expect(restored.color, kAvatarPalette.last);
      expect(restored.themeMode, ThemeMode.dark);
      expect(restored.language, AppLanguage.italian);
      expect(restored.showLineNumbers, isTrue);
      expect(restored.wordWrap, isFalse);
      expect(restored.showPlaceholder, isFalse);
      expect(restored.showOthersCursors, isFalse);
      expect(restored.errorReports, isTrue);
    });

    test('falls back per field on a payload it does not recognize', () {
      final cubit = UserSettingsCubit(
        config: testConfig,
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
            'errorReports': 'yes',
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
      expect(cubit.state.showOthersCursors, isTrue);
      expect(cubit.state.errorReports, isNull);
    });

    test('stores under the settings key of the app', () {
      final storage = MemoryStorage();
      UserSettingsCubit(config: otherConfig, storage: storage).setName('Ada');

      expect(storage.read('UserSettings'), isNull);
      expect(storage.read('OtherUserSettings'), containsPair('name', 'Ada'));
    });

    test('turns the error reports on only after a yes', () async {
      final handler = RecordingReportHandler();
      final root = createAppLogger()..addHandler(handler);
      final scoped = root.getConfiguredInstance(prefix: 'Room');
      await getIt.unregister<EnLogger>(instanceName: LogScope.settings.name);
      getIt.registerSingleton<EnLogger>(
        root.getConfiguredInstance(),
        instanceName: LogScope.settings.name,
      );
      final storage = MemoryStorage();
      final cubit = UserSettingsCubit(config: testConfig, storage: storage)
        ..applyErrorReports();
      scoped.error('not asked');
      cubit.setErrorReports(value: true);
      scoped.error('yes');
      cubit.setErrorReports(value: false);
      scoped.error('no');
      cubit.setErrorReports(value: true);
      root.applyConfig(appLoggerConfig(errorReports: false));
      UserSettingsCubit(
        config: testConfig,
        storage: storage,
      ).applyErrorReports();
      scoped.error('restored');
      await pumpEventQueue();

      expect(handler.reports, ['yes', 'restored']);
    });

    test('displayName stands in for a name the user never typed', () {
      final cubit = UserSettingsCubit(
        config: testConfig,
        storage: MemoryStorage(),
      );
      expect(cubit.state.displayName, kDefaultUserName);

      cubit.setName('  ');
      expect(cubit.state.displayName, kDefaultUserName);

      cubit.setName('Ada');
      expect(cubit.state.displayName, 'Ada');
    });
  });
}
