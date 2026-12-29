// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/relay/server/store.dart';
import 'package:meta/meta.dart';

/// Whether a room whose last entry is [lastSeq] takes a snapshot up to
/// [upToSeq] in place of [stored].
@internal
bool acceptsSnapshot({
  required int upToSeq,
  required int lastSeq,
  required RelaySnapshotRecord? stored,
}) =>
    upToSeq <= lastSeq && upToSeq >= (stored?.upToSeq ?? 0);
