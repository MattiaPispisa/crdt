// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_server.dart';

import 'slow_calls.dart';

/// The calls of a [CRDTServerRegistry] that a [SlowRegistry] can hold up.
enum RegistryCall { hasDocument, getDocument, getLatestSnapshot, applyChange }

/// A registry whose calls take time, as those of a database.
class SlowRegistry extends InMemoryCRDTServerRegistry
    with SlowCalls<RegistryCall> {
  @override
  Future<bool> hasDocument(String documentId) =>
      slowly(RegistryCall.hasDocument, () => super.hasDocument(documentId));

  @override
  Future<CRDTDocument?> getDocument(String documentId) =>
      slowly(RegistryCall.getDocument, () => super.getDocument(documentId));

  @override
  Future<Snapshot?> getLatestSnapshot(String documentId) => slowly(
        RegistryCall.getLatestSnapshot,
        () => super.getLatestSnapshot(documentId),
      );

  @override
  Future<bool> applyChange(String documentId, Change change) => slowly(
        RegistryCall.applyChange,
        () => super.applyChange(documentId, change),
      );
}
