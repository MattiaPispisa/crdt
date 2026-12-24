// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:en_logger/en_logger.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';
import 'package:greyhound_core/src/routing/app_router.dart';
import 'package:greyhound_core/src/services/room/room_library.dart';

/// The app-wide service locator.
final GetIt getIt = GetIt.instance;

/// Registers the app services in [getIt]: [config], the root [EnLogger], one
/// logger per [LogScope], the [RoomLibrary] and the [GoRouter].
///
/// Call it once, before anything logs.
void setupServiceLocator(GreyhoundConfig config) {
  getIt.registerSingleton<GreyhoundConfig>(config);
  final logger = createAppLogger();
  getIt.registerSingleton<EnLogger>(logger);
  for (final scope in LogScope.values) {
    getIt.registerLazySingleton<EnLogger>(
      () => logger.getConfiguredInstance(prefix: scope.prefix),
      instanceName: scope.name,
    );
  }
  getIt
    ..registerLazySingleton<RoomLibrary>(RoomLibrary.new)
    ..registerLazySingleton<GoRouter>(createAppRouter);
}

/// The logger of [scope], whose logs carry [LogScope.prefix].
EnLogger loggerFor(LogScope scope) => getIt<EnLogger>(instanceName: scope.name);
