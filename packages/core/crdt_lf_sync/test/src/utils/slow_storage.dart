// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_persistence/crdt_lf_persistence.dart';
import 'package:persistence_conformance/persistence_conformance.dart';

import 'slow_calls.dart';

/// The writes that a [SlowStorageBackend] can hold up.
enum StorageCall { saveChanges, saveSnapshot }

/// A backend in memory whose writes take time, as those of a disk.
class SlowStorageBackend
    with SlowCalls<StorageCall>
    implements CRDTStorageBackend {
  SlowStorageBackend()
      : _documents = {},
        _peers = {};

  final Map<String, CRDTDocumentStorage> _documents;
  final Map<String, PeerId> _peers;

  @override
  CRDTDocumentStorage storageForDocument(String documentId) =>
      _documents.putIfAbsent(
        documentId,
        () => CRDTDocumentStorage(
          changes: _SlowChanges(documentId, this),
          snapshots: _SlowSnapshots(documentId, this),
        ),
      );

  @override
  CRDTPeerIdStorage peerIdStorageForDocument(String documentId) =>
      InMemoryPeerIdStorage(documentId, _peers);

  @override
  Set<String> get documentIds => {..._documents.keys, ..._peers.keys};

  @override
  void deleteDocument(String documentId) {
    _documents.remove(documentId);
    _peers.remove(documentId);
  }

  @override
  void close() {}
}

class _SlowChanges extends InMemoryChangeStorage {
  _SlowChanges(super.documentId, this._calls);

  final SlowCalls<StorageCall> _calls;

  @override
  Future<void> saveChanges(List<Change> changes) => _calls.slowly(
        StorageCall.saveChanges,
        () async => super.saveChanges(changes),
      );
}

class _SlowSnapshots extends InMemorySnapshotStorage {
  _SlowSnapshots(super.documentId, this._calls);

  final SlowCalls<StorageCall> _calls;

  @override
  Future<void> saveSnapshot(Snapshot snapshot) => _calls.slowly(
        StorageCall.saveSnapshot,
        () async => super.saveSnapshot(snapshot),
      );
}
