// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:greyhound_core/l10n/gen/app_l10n.dart';
import 'package:greyhound_core/src/application/application.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';
import 'package:greyhound_core/src/logging/uncaught_errors.dart';
import 'package:greyhound_core/src/widgets/code_element_builder.dart'
    show warmUpHighlight;
import 'package:hive/hive.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:path_provider/path_provider.dart';

/// Starts the app that [config] describes: registers the services, opens the
/// storage and runs [GreyhoundApp].
///
/// Call it once, from `main`. With a [GreyhoundConfig.errorReportHandler], it
/// also logs the uncaught errors.
Future<void> runGreyhound(GreyhoundConfig config) {
  setupServiceLocator(config);
  Future<void> start() => _start(config);
  return config.errorReportHandler == null
      ? start()
      : logUncaughtErrors(loggerFor(LogScope.app), start);
}

Future<void> _start(GreyhoundConfig config) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Now, so a link that arrives while the storage opens is not lost.
  getIt<GoRouter>();
  final logger = loggerFor(LogScope.app);

  final dataPath = kIsWeb
      ? null
      : (await getApplicationSupportDirectory()).path;

  // Backs [UserSettingsCubit] and [RoomsCubit].
  HydratedBloc.storage = await HydratedStorage.build(
    storageDirectory: dataPath == null
        ? HydratedStorageDirectory.web
        : HydratedStorageDirectory(dataPath),
  );
  logger.info('Settings storage ready');

  // Backs the per-room document cache, so a reload without a connection
  // reopens the room instead of an empty page.
  if (dataPath != null) {
    Hive.init(dataPath);
  }
  CRDTHive.initialize();
  logger.info('Room storage ready');

  runApp(const GreyhoundApp());
  logger.info('App started, ${config.serverDescription}');

  // Not before runApp: this is tens of milliseconds of work, and nothing on
  // screen needs it until the first code block. See `warmUpHighlight`.
  WidgetsBinding.instance.addPostFrameCallback((_) => warmUpHighlight());
}

/// The app theme for [brightness], seeded from [seed] so light and dark stay
/// two views of the same palette.
ThemeData greyhoundTheme(Color seed, Brightness brightness) {
  return ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: brightness),
  );
}

/// The root widget, themed and named by the registered [GreyhoundConfig].
///
/// Register the services with [setupServiceLocator] before building it.
class GreyhoundApp extends StatelessWidget {
  /// Creates the root widget.
  const GreyhoundApp({super.key});

  @override
  Widget build(BuildContext context) {
    final config = getIt<GreyhoundConfig>();
    // Above the MaterialApp so every route reads the same instances.
    return MultiBlocProvider(
      providers: [
        // First and not lazy: it reads what the settings are about to drop.
        BlocProvider(create: (_) => RoomsCubit(config: config), lazy: false),
        BlocProvider(
          create: (_) => UserSettingsCubit(config: config)..applyErrorReports(),
        ),
        BlocProvider(create: (_) => OfferedPasswordCubit()),
      ],
      // Only what the MaterialApp itself needs is read here, so typing a name
      // does not rebuild the whole app. A record compares by value, so the
      // selector still filters out every other change.
      child: BlocSelector<UserSettingsCubit, UserSettingsState, _Appearance>(
        selector: (userSettings) => (
          themeMode: userSettings.themeMode,
          language: userSettings.language,
        ),
        builder: (context, appearance) => MaterialApp.router(
          title: config.appName,
          theme: greyhoundTheme(config.themeSeed, Brightness.light),
          darkTheme: greyhoundTheme(config.themeSeed, Brightness.dark),
          debugShowCheckedModeBanner: false,
          themeMode: appearance.themeMode,
          // `null` on AppLanguage.system: the framework then resolves the
          // device language against supportedLocales.
          locale: appearance.language.locale,
          localizationsDelegates: AppL10n.localizationsDelegates,
          supportedLocales: AppL10n.supportedLocales,
          routerConfig: getIt<GoRouter>(),
        ),
      ),
    );
  }
}

/// What the [MaterialApp] itself reads from the user's settings.
typedef _Appearance = ({ThemeMode themeMode, AppLanguage language});
