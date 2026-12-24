// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:greyhound_core/greyhound_core.dart';

import 'helpers/app_logo.dart';

/// Registers the app services before every test file, like `main` does.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setupServiceLocator();
  provideAppLogo();
  await testMain();
}
