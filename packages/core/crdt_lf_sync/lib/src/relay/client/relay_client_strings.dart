// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:meta/meta.dart';

/// The strings of the faults of the relay mode.
@internal
abstract final class RelayClientStrings {
  static const importRoomState =
      'Could not import the room state the relay served';
  static const encodeChanges = 'Could not encode the changes for the relay';
  static const takeSnapshot = 'Could not take the snapshot the relay asked for';

  static String importChanges(int count) =>
      'Could not import $count change blob(s) the relay rebroadcast';
}
