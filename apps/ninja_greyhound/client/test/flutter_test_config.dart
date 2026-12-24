// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:greyhound_core/greyhound_core.dart';
import 'package:ninja_greyhound_client/config.dart';

/// Registers the app services before every test file, like `main` does.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setupServiceLocator(ninjaConfig);
  await testMain();
}
