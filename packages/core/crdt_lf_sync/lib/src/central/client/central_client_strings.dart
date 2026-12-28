// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:meta/meta.dart';

/// The strings of the faults of the server-client mode.
@internal
abstract final class CentralClientStrings {
  static const importState = 'Could not import the state the server served';

  static String applyChange(Object changeId) =>
      'Could not apply change $changeId from the server';
}
