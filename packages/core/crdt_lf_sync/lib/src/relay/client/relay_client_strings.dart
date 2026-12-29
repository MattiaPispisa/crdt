// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:meta/meta.dart';

/// The strings of the faults of the relay mode.
@internal
abstract final class RelayClientStrings {
  static const importRoomState =
      'Could not import the room state the relay served';
  static const encodeChanges = 'Could not encode the changes for the relay';
  static const takeSnapshot = 'Could not take the snapshot the relay asked for';

  static const gapInRoomState =
      'The room lacks changes that later ones depend on';

  static const changesOnlyInSnapshot =
      'The snapshot of the document holds changes that neither its history '
      'nor the relay has';

  static String missingAuthors(Iterable<PeerId> authors) =>
      'Written by: ${authors.join(', ')}';

  static String missingChanges(Iterable<OperationId> ids) =>
      'Missing: ${ids.join(', ')}';

  static String importChanges(int count) =>
      'Could not import $count change blob(s) the relay rebroadcast';
}
