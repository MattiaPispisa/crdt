// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';

/// What this build reads: [declared] and the built-in handlers, or what
/// [document] describes when nothing was declared.
DocumentCapabilities readableCapabilities(
  CRDTDocument document,
  DocumentCapabilities? declared,
) =>
    declared == null
        ? document.describeBuildCapabilities()
        : DocumentCapabilities({
            ...CRDTDocument.builtInCapabilities.byHandlerType,
            ...declared.byHandlerType,
          });

/// [readable] as an opening message states it, `null` when it claims nothing.
SyncCapabilities? toStatedCapabilities(
  DocumentCapabilities readable, {
  required bool complete,
}) =>
    readable.isEmpty ? null : SyncCapabilities(readable, complete: complete);
