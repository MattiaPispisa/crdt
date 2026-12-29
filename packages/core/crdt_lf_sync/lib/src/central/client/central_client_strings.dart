// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:meta/meta.dart';

/// The strings of the faults of the server-client mode.
@internal
abstract final class CentralClientStrings {
  static const importState = 'Could not import the state the server served';

  static const changesOnlyInSnapshot =
      'The snapshot of the document holds changes that neither its history '
      'nor the server has';

  static String missingAuthors(Iterable<PeerId> authors) =>
      'Written by: ${authors.join(', ')}';

  static String applyChange(Object changeId) =>
      'Could not apply change $changeId from the server';
}
