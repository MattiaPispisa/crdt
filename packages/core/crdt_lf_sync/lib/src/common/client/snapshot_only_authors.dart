// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:meta/meta.dart';

/// The authors whose last change in the snapshot of [document] is neither in a
/// server at [serverVersion], nor in the history of [document], nor in
/// [unsent]; and those of [pruned] that the server lacks.
///
/// A server that lacks such a change can get it from no message of this
/// client.
@internal
Set<PeerId> snapshotOnlyAuthors(
  CRDTDocument document, {
  required VersionVector serverVersion,
  required VersionVector pruned,
  Iterable<Change> unsent = const [],
}) {
  final snapshot = document.snapshot;
  if (snapshot == null) {
    return const {};
  }
  final missing = {
    for (final MapEntry(key: author, value: clock)
        in snapshot.versionVector.entries)
      if (!serverVersion.hasSeen(author, clock)) OperationId(author, clock),
  };
  for (final change in document.exportChangesNewerThan(serverVersion)) {
    missing.remove(change.id);
  }
  for (final change in unsent) {
    missing.remove(change.id);
  }
  return {
    for (final id in missing) id.peerId,
    for (final MapEntry(key: author, value: clock) in pruned.entries)
      if (!serverVersion.hasSeen(author, clock)) author,
  };
}
