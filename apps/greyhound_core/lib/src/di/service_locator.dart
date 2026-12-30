// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:en_logger/en_logger.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';
import 'package:greyhound_core/src/routing/app_router.dart';

/// The app-wide service locator.
final GetIt getIt = GetIt.instance;

/// Registers the app services in [getIt]: [config], the root [EnLogger], one
/// logger per [LogScope] and the [GoRouter].
///
/// Call it once, before anything logs.
void setupServiceLocator(GreyhoundConfig config) {
  getIt.registerSingleton<GreyhoundConfig>(config);
  final logger = createAppLogger();
  // Before the scoped loggers: they copy the handlers of the root one.
  if (config.errorReportHandler case final handler?) {
    logger.addHandler(handler);
  }
  getIt.registerSingleton<EnLogger>(logger);
  for (final scope in LogScope.values) {
    getIt.registerLazySingleton<EnLogger>(
      () => logger.getConfiguredInstance(prefix: scope.prefix),
      instanceName: scope.name,
    );
  }
  getIt.registerLazySingleton<GoRouter>(() => createAppRouter(config: config));
}

/// The logger of [scope], whose logs carry [LogScope.prefix].
EnLogger loggerFor(LogScope scope) => getIt<EnLogger>(instanceName: scope.name);
