// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/screens/settings_screen.dart';
import 'package:greyhound_core/src/widgets/select.dart';

import 'helpers/localized_app.dart';
import 'helpers/memory_storage.dart';
import 'helpers/recording_report_sink.dart';
import 'helpers/router_app.dart';
import 'helpers/test_config.dart';

void main() {
  testWidgets('SettingsScreen stores the picked theme mode', (tester) async {
    final cubit = UserSettingsCubit(
      config: testConfig,
      storage: MemoryStorage(),
    );
    await tester.pumpWidget(
      BlocProvider.value(
        value: cubit,
        child: localizedApp(const SettingsScreen()),
      ),
    );

    expect(cubit.state.themeMode, ThemeMode.system);

    await tester.tap(find.text('Dark'));
    await tester.pump();

    expect(cubit.state.themeMode, ThemeMode.dark);
  });

  testWidgets('SettingsScreen stores the editor options', (tester) async {
    final cubit = UserSettingsCubit(
      config: testConfig,
      storage: MemoryStorage(),
    );
    await tester.pumpWidget(
      BlocProvider.value(
        value: cubit,
        child: localizedApp(const SettingsScreen()),
      ),
    );

    expect(cubit.state.showLineNumbers, isFalse);
    expect(cubit.state.wordWrap, isTrue);
    expect(cubit.state.showPlaceholder, isTrue);
    expect(cubit.state.showOthersCursors, isTrue);

    // The switches sit below the fold of the test surface, far enough down
    // that the ListView has not built them yet.
    Future<void> toggle(String label) async {
      await tester.scrollUntilVisible(find.text(label), 100);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await toggle('Line numbers');
    await toggle('Word wrap');
    await toggle('Other people’s cursors');
    await toggle('Sample document');

    expect(cubit.state.showLineNumbers, isTrue);
    expect(cubit.state.wordWrap, isFalse);
    expect(cubit.state.showPlaceholder, isFalse);
    expect(cubit.state.showOthersCursors, isFalse);
  });

  testWidgets('SettingsScreen stores the picked language', (tester) async {
    final cubit = UserSettingsCubit(
      config: testConfig,
      storage: MemoryStorage(),
    );
    await tester.pumpWidget(
      BlocProvider.value(
        value: cubit,
        child: localizedApp(const SettingsScreen()),
      ),
    );

    expect(cubit.state.language, AppLanguage.system);

    // The list lives behind a menu, so the menu has to be opened first.
    await tester.tap(find.byType(Select<AppLanguage>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Italiano').last);
    await tester.pumpAndSettle();

    expect(cubit.state.language, AppLanguage.italian);
  });

  testWidgets('SettingsScreen reads Italian under an it locale', (
    tester,
  ) async {
    final cubit = UserSettingsCubit(
      config: testConfig,
      storage: MemoryStorage(),
    );
    await tester.pumpWidget(
      BlocProvider.value(
        value: cubit,
        child: localizedApp(const SettingsScreen(), locale: const Locale('it')),
      ),
    );

    expect(find.text('Impostazioni'), findsOneWidget);
    expect(find.text('Aspetto'), findsOneWidget);
    expect(find.text('Scuro'), findsOneWidget);
  });

  testWidgets('SettingsScreen presents the app of the configuration', (
    tester,
  ) async {
    await useOtherConfig();
    await tester.pumpWidget(
      BlocProvider(
        create: (_) =>
            UserSettingsCubit(config: otherConfig, storage: MemoryStorage()),
        child: localizedApp(const SettingsScreen(), locale: const Locale('it')),
      ),
    );

    expect(
      find.image(const AssetImage('assets/images/other_logo.png')),
      findsOneWidget,
    );
    expect(find.text('Other App'), findsOneWidget);
    expect(find.text("Un'altra app."), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Codice sorgente dell’app'), 100);
    expect(find.text('https://example.com/other'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Informativa sulla privacy'),
      100,
    );
    expect(find.text('https://example.com/privacy'), findsOneWidget);
  });

  testWidgets('SettingsScreen offers no error reports without a sink', (
    tester,
  ) async {
    await useOtherConfig();
    await pumpRouterApp(tester, initialLocation: '/settings');

    await tester.scrollUntilVisible(find.text('Links'), 100);

    expect(find.text('Error reports'), findsNothing);
  });

  testWidgets('SettingsScreen shows and changes the choice about the error '
      'reports', (tester) async {
    await useOtherConfig(sink: RecordingReportSink());
    final router = await pumpRouterApp(tester, initialLocation: '/settings');
    ErrorReportConsent consent() =>
        contextOf(router).read<ErrorReportConsentCubit>().state;

    final toggle = find.widgetWithText(
      SwitchListTile,
      'Tell the developer when something goes wrong, without documents, '
      'passwords, names or room IDs',
    );
    bool isOn() => tester.widget<SwitchListTile>(toggle).value;
    await tester.scrollUntilVisible(find.text('Error reports'), 100);
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    expect(isOn(), isFalse);

    for (final (on, expected) in [
      (true, ErrorReportConsent.yes),
      (false, ErrorReportConsent.no),
    ]) {
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(consent(), expected);
      expect(isOn(), on);
    }
  });
}
