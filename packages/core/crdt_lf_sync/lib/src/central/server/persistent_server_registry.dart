// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_persistence/crdt_lf_persistence.dart';
import 'package:crdt_lf_sync/src/central/server/'
    'document_catalog.dart';
import 'package:crdt_lf_sync/src/central/server/registry.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';

/// A [CRDTServerRegistry] that keeps every document it serves on disk.
///
/// It holds the live [CRDTDocument]s and routes to them, the way any registry
/// does. It never reads or writes storage by hand. Each document gets a
/// [CRDTDocumentPersistence], which follows [CRDTDocument.events] and writes
/// down what each event reports. So a change applied here is stored, a
/// snapshot replaces the one before it, and a prune drops exactly the changes
/// it covered — all of it batched, and inside a
/// [CRDTDocumentStorage.transaction] where the backend has one.
///
/// It works on any adapter, because it only ever sees the storage contract:
///
/// ```dart
/// final registry = PersistentServerRegistry(
///   backend: await CRDTHive.open(),
///   compactAfter: 500,
/// );
/// ```
///
/// Documents are opened lazily: a document costs nothing until something asks
/// for it. Getting one back **out** of memory never happens on its own. Call
/// [releaseDocument] when a room empties, or pass `idleAfter` and let the
/// registry do it. With neither, a server holds every document it has ever
/// been asked for.
///
/// Call [close] on shutdown. It flushes every open document.
class PersistentServerRegistry
    with CRDTServerRegistryDocuments
    implements CRDTServerRegistry {
  /// Creates a registry that stores its documents in [backend].
  ///
  /// [backend] is what an adapter opens: `CRDTHive.open()`, `CRDTDrift.open()`
  /// or `CRDTSqlite.open()`. It is asked for a document's storages the first
  /// time that document is needed,
  /// and for the identity the server writes it under — so a restarted server
  /// is the same author it was before, instead of growing every document's
  /// version vector by an entry that never leaves.
  ///
  /// [catalog] is what answers `documentIds`, `hasDocument` and
  /// `documentCount`. It defaults to a [BackendDocumentCatalog] over
  /// [backend], which is what makes the server find its documents again after
  /// a restart. Pass an [InMemoryServerDocumentCatalog] for a server that
  /// should start empty and fill up as clients name their documents.
  ///
  /// [writeDelay] is how long a change waits for the ones after it, so a burst
  /// of edits is one write instead of twenty. It leaves a window where a change
  /// is acknowledged to a client but not yet on disk. That is safe: a client
  /// reconciles at the next handshake and re-sends whatever the server no
  /// longer has. Pass [Duration.zero] to make the window as small as it gets.
  ///
  /// [compactAfter] snapshots and prunes a document once its store holds more
  /// than that many changes. Leave it `null` to keep the whole log.
  ///
  /// [keepSnapshots] is how many snapshots each document keeps on the disk, as
  /// on `CRDTDocumentPersistence.open`.
  ///
  /// [idleAfter] releases a document that nothing has asked for in that long,
  /// the way [releaseDocument] does. The countdown starts again when the
  /// document cannot be written. Leave it `null` and a document stays open
  /// until [releaseDocument] or [close] is called. See [releaseDocument] for
  /// the one race it has, and why the explicit call does not.
  ///
  /// [onError] is called when a write fails, also the one of a release.
  /// Without it a failed write is silent. What it carried stays queued and is
  /// tried again, until [close] or [removeDocument] closes the document. A
  /// release by `idleAfter` that fails to close a storage is reported here too.
  PersistentServerRegistry({
    required CRDTStorageBackend backend,
    ServerDocumentCatalog? catalog,
    Duration writeDelay = const Duration(milliseconds: 250),
    int? compactAfter,
    int? keepSnapshots = 1,
    Duration? idleAfter,
    void Function(Object error, StackTrace stack)? onError,
  })  : _backend = backend,
        _catalog = catalog ?? BackendDocumentCatalog(backend),
        _writeDelay = writeDelay,
        _compactAfter = compactAfter,
        _keepSnapshots = keepSnapshots,
        _idleAfter = idleAfter,
        _onError = onError,
        _slots = <String, _DocumentSlot>{},
        _feed = DocumentSnapshotFeed() {
    _startSnapshots();
  }

  final CRDTStorageBackend _backend;
  final ServerDocumentCatalog _catalog;
  final Duration _writeDelay;
  final int? _compactAfter;
  final int? _keepSnapshots;
  final Duration? _idleAfter;
  final void Function(Object error, StackTrace stack)? _onError;

  /// What goes on with each document, while something does.
  ///
  /// A slot stays here from its first step to its last one, see
  /// [_dropIfUnused].
  final Map<String, _DocumentSlot> _slots;

  /// [close] has run, so nothing must be opened again.
  bool _closed = false;

  /// Counts the removals that started or ended. A lookup that sees it move
  /// may have read the catalog before a removal, so it looks again.
  int _removalSteps = 0;

  final DocumentSnapshotFeed _feed;

  @override
  Stream<ServerSnapshot> get snapshots => _feed.snapshots;

  void _startSnapshots() => _feed.start(onSnapshot: _waitForStored);

  /// Waits until the storage of the document can bring back the version of
  /// [taken]. Throws when the document closes first.
  ///
  /// It reads the slot and never calls [_openDocument]: a snapshot taken while
  /// a document is released must not open it again.
  Future<void> _waitForStored(ServerSnapshot taken) async {
    final opening = _slots[taken.documentId]?.opening;
    if (opening == null) {
      throw StateError('${taken.documentId} is not open');
    }
    await (await opening).persistence.whenStored(taken.snapshot.versionVector);
  }

  /// The catalog this registry keeps its document ids in.
  ServerDocumentCatalog get catalog => _catalog;

  /// Where this registry keeps its documents.
  CRDTStorageBackend get backend => _backend;

  @override
  Future<void> addDocument(String documentId, {PeerId? author}) async {
    if (await hasDocument(documentId)) {
      return;
    }
    // Opened now rather than on the first read, so a document that was just
    // added is already following its storage when the first change lands —
    // and before the catalog, because a catalog that stores identities would
    // mint one first, and a stored id always beats the `author` handed in.
    await _openDocument(documentId, author: author);
    await _catalog.add(documentId);
  }

  @override
  Future<CRDTDocument?> getDocument(String documentId) async {
    return (await _findDocument(documentId))?.document;
  }

  @override
  Future<bool> hasDocument(String documentId) async {
    if (_slots[documentId]?.isServed ?? false) {
      return true;
    }
    return (await _servedIds()).contains(documentId);
  }

  @override
  Future<Set<String>> get documentIds => _servedIds();

  Future<Set<String>> _servedIds() async {
    while (true) {
      final steps = _removalSteps;
      final ids = await _catalog.documentIds;
      if (steps == _removalSteps) {
        return ids.where((id) => _slots[id]?.removing == null).toSet();
      }
    }
  }

  /// Waits for the snapshot and the prune it caused to reach the disk.
  ///
  /// The waiting is the point: a caller that broadcasts this snapshot has to
  /// know it survives a crash before the clients start replaying against it.
  /// Throws when either write fails.
  @override
  Future<void> afterSnapshot(String documentId, Snapshot snapshot) async {
    final open = await _findDocument(documentId);
    if (open == null) {
      throw ArgumentError.value(documentId, 'documentId', 'no such document');
    }
    await open.persistence.flush(throwOnError: true);
  }

  /// The newest snapshot of [documentId], once the storage can bring back its
  /// version.
  ///
  /// `null` when this registry does not serve [documentId], and `null` when it
  /// serves it but no snapshot has been taken yet.
  @override
  Future<Snapshot?> getLatestSnapshot(String documentId) async {
    final open = await _findDocument(documentId);
    if (open == null) {
      return null;
    }
    final _OpenDocument(:document, :persistence) = open;
    var snapshot = await persistence.storage.snapshots.getLatestSnapshot();
    // It can be older than the history the document already pruned.
    for (var newest = document.snapshot;
        newest != null && newest.id != snapshot?.id;
        newest = document.snapshot) {
      await persistence.whenStored(newest.versionVector);
      snapshot = newest;
    }
    return snapshot;
  }

  /// Forgets [documentId]: flushes it, closes it, and drops it from the
  /// catalog.
  ///
  /// **With the default catalog this deletes what the document holds** — see
  /// [BackendDocumentCatalog]. Use [releaseDocument] to get a document out of
  /// memory and keep it on disk.
  ///
  /// From this call on the document does not exist. An [addDocument] made
  /// meanwhile waits for the removal to end, then adds the document again. When
  /// the removal fails, the document exists again.
  @override
  Future<void> removeDocument(String documentId) {
    final slot = _slots.putIfAbsent(documentId, _DocumentSlot.new);
    return slot.remove(() => _remove(documentId, slot));
  }

  Future<void> _remove(String documentId, _DocumentSlot slot) async {
    _removalSteps++;
    try {
      // A release that cannot write leaves the document open.
      while (slot.releasing != null) {
        await slot.releasing;
      }
      await _startRelease(documentId, mustWrite: false);
      await _catalog.remove(documentId);
    } finally {
      slot.onRemoved();
      _dropIfUnused(documentId);
      _removalSteps++;
    }
  }

  /// Writes what [documentId] is holding, closes it, and lets go of it.
  ///
  /// The other half of the lazy open. A document stays in memory once it has
  /// been asked for, so a server that never calls this holds every room it has
  /// ever served. Call it when the last client of a room disconnects.
  ///
  /// The id stays in the catalog — the document is still served, it is just
  /// not in memory. That is what separates this from [removeDocument]. The
  /// next [getDocument] reads it back from the storage.
  ///
  /// When the write fails, `onError` hears of it and the document stays open
  /// with what waits: nothing is lost, and the next release tries again. The
  /// future completes without an error then. It fails when the storage does not
  /// close.
  ///
  /// One rule: **the document must not be in use.** This disposes it, and a
  /// caller holding the [CRDTDocument] a previous [getDocument] handed back
  /// would be writing into a disposed one. Every session in this package
  /// re-reads through [getDocument], so calling this between two requests is
  /// safe; `idleAfter` takes the same risk on a timer, which is why it should
  /// be far longer than a request takes.
  Future<void> releaseDocument(String documentId) {
    final releasing = _startRelease(documentId, mustWrite: true);
    // A failed open leaves a countdown, and nothing else. Not in
    // [_startRelease]: a removal calls it before its slot shows the removal.
    _dropIfUnused(documentId);
    return releasing;
  }

  /// With [mustWrite], a document that cannot be written stays open.
  Future<void> _startRelease(String documentId, {required bool mustWrite}) {
    return _slots[documentId]
            ?.release(() => _release(documentId, mustWrite: mustWrite)) ??
        Future<void>.value();
  }

  Future<void> _release(String documentId, {required bool mustWrite}) async {
    final slot = _slots[documentId]!;
    _OpenDocument? stillOpen;
    try {
      final open = await slot.opening!;
      // Lets the feed see the snapshots taken so far, but not one of the last
      // write: a listener that reads its document would open it again.
      await Future<void>.delayed(Duration.zero);
      await _feed.untrack(documentId);
      if (mustWrite && !await open.write()) {
        stillOpen = open;
      } else {
        await open.dispose();
      }
    } finally {
      slot.onReleased();
      if (stillOpen == null) {
        slot.letGo();
      } else {
        _feed.track(documentId, stillOpen.document);
        _touch(documentId, slot);
      }
      _dropIfUnused(documentId);
    }
  }

  /// Flushes and closes every open document.
  ///
  /// The catalog is left as it is: it describes what this server serves, and
  /// that is still true after a shutdown.
  ///
  /// Asking this registry for a document afterwards throws a [StateError].
  @override
  Future<void> close() async {
    _closed = true;
    for (final slot in _slots.values) {
      slot.stopCountdown();
    }

    // First, so that nothing here writes a document after its removal.
    for (final removing
        in _slots.values.map((slot) => slot.removing).nonNulls.toList()) {
      // Its caller gets the error.
      await tryCatchIgnore(() => removing);
    }

    // A loop, not one pass: an open started before `_closed` was set is still
    // in flight, and it installs its entry when it lands. A single pass over
    // the map would leave that document writing for the life of the process.
    while (_slots.values.any((slot) => slot.opening != null)) {
      final releasing =
          _slots.values.map((slot) => slot.releasing).nonNulls.toList();
      final opening = _slots.values
          .where((slot) => slot.releasing == null)
          .map((slot) => slot.opening)
          .nonNulls
          .toList();
      for (final slot in _slots.values) {
        slot.letGo();
      }

      for (final release in releasing) {
        try {
          await release;
        } catch (error, stack) {
          _onError?.call(error, stack);
        }
      }
      for (final open in opening) {
        try {
          await (await open).dispose();
        } catch (error, stack) {
          // One document that cannot be written must not keep the others open.
          _onError?.call(error, stack);
        }
      }
    }

    _slots.removeWhere((_, slot) => slot.isUnused);
    await _feed.close();
  }

  /// The open document for [documentId], or `null` when this registry does not
  /// serve it.
  Future<_OpenDocument?> _findDocument(String documentId) async {
    while (true) {
      final steps = _removalSteps;
      if (!await hasDocument(documentId)) {
        return null;
      }
      final releasing = _slots[documentId]?.releasing;
      if (releasing != null) {
        await tryCatchIgnore(() => releasing);
      }
      if (steps == _removalSteps) {
        final open = await _openDocument(documentId);
        if (steps == _removalSteps) {
          return open;
        }
      }
    }
  }

  /// The open document for [documentId], opening it if this is the first ask.
  Future<_OpenDocument> _openDocument(String documentId, {PeerId? author}) {
    // The one place every open goes through, so one check covers them all.
    if (_closed) {
      throw StateError(
        'this registry is closed, so $documentId cannot be opened',
      );
    }

    // A release of this document is still writing. Opening now would hand back
    // the very document it is about to dispose, so wait and open a fresh one.
    // A removal deletes what the storage holds, so it goes first too.
    final slot = _slots.putIfAbsent(documentId, _DocumentSlot.new);
    final leaving = slot.removing ?? slot.releasing;
    if (leaving != null) {
      return tryCatchIgnore(() => leaving)
          .then((_) => _openDocument(documentId, author: author));
    }

    _touch(documentId, slot);

    return slot.open(() => _restore(documentId, author));
  }

  Future<_OpenDocument> _restore(String documentId, PeerId? author) async {
    try {
      final open = await _backend.openDocument(
        documentId,
        author: author,
        onDocument: (document) => _feed.track(documentId, document),
        writeDelay: _writeDelay,
        compactAfter: _compactAfter,
        keepSnapshots: _keepSnapshots,
        onError: _onError,
      );
      return _OpenDocument(open.document, open.persistence);
    } catch (_) {
      await _feed.untrack(documentId);
      // A failed open must not be cached: the next caller retries instead of
      // getting the same broken future for as long as the server lives.
      _slots[documentId]?.letGo();
      _dropIfUnused(documentId);
      rethrow;
    }
  }

  /// Restarts the idle countdown of [documentId], if there is one.
  void _touch(String documentId, _DocumentSlot slot) {
    final idleAfter = _idleAfter;
    if (idleAfter == null || _closed) {
      return;
    }

    slot.startCountdown(idleAfter, () async {
      try {
        await releaseDocument(documentId);
      } catch (error, stack) {
        // The storage did not close, and nobody awaits this release.
        _onError?.call(error, stack);
      }
    });
  }

  /// Forgets the slot of [documentId] once nothing goes on there.
  void _dropIfUnused(String documentId) {
    if (_slots[documentId]?.isUnused ?? false) {
      _slots.remove(documentId);
    }
  }
}

/// What a registry does with one document: opening it, holding it open,
/// releasing it, removing it.
class _DocumentSlot {
  // The future, not the document: two callers arriving together share one open
  // instead of restoring the same document twice. It stays during a release.
  Future<_OpenDocument>? _opening;

  // A release writes before it closes, so it takes as long as a write takes.
  // An open arriving in that window has to wait for it: the storage is about
  // to be closed, and a backend hands the same storage back for the same
  // document.
  Future<void>? _releasing;

  // The registry does not serve the document meanwhile, whatever the catalog
  // says.
  Future<void>? _removing;

  Timer? _countdown;

  /// The document that is open, being opened or being released.
  Future<_OpenDocument>? get opening => _opening;

  Future<void>? get releasing => _releasing;

  Future<void>? get removing => _removing;

  bool get isServed =>
      _opening != null && _releasing == null && _removing == null;

  /// Whether nothing goes on. A release has its [opening], and a failed open
  /// can leave a countdown that a shutdown must find.
  bool get isUnused =>
      _opening == null && _removing == null && _countdown == null;

  Future<_OpenDocument> open(Future<_OpenDocument> Function() start) =>
      _opening ??= start();

  /// Forgets the document, unless a release still holds it.
  void letGo() {
    if (_releasing == null) {
      _opening = null;
    }
  }

  /// Stops the countdown, and runs [start] when the document is open.
  ///
  /// It joins a release that still runs, rather than reporting a document as
  /// let go while its last write is in flight.
  Future<void> release(Future<void> Function() start) {
    stopCountdown();
    return _opening == null ? Future<void>.value() : _releasing ??= start();
  }

  void onReleased() => _releasing = null;

  /// Joins a removal that still runs.
  Future<void> remove(Future<void> Function() start) => _removing ??= start();

  void onRemoved() => _removing = null;

  void startCountdown(Duration duration, void Function() onEnd) {
    stopCountdown();
    _countdown = Timer(duration, onEnd);
  }

  void stopCountdown() {
    _countdown?.cancel();
    _countdown = null;
  }
}

/// A document this registry holds open, and what it holds open with it.
class _OpenDocument {
  _OpenDocument(this.document, this.persistence);

  final CRDTDocument document;
  final CRDTDocumentPersistence persistence;

  /// Writes what is waiting, and what comes meanwhile. Returns whether the
  /// storage can bring back the whole document.
  Future<bool> write() async {
    try {
      do {
        await persistence.flush(throwOnError: true);
      } while (persistence.hasUnwrittenChanges &&
          !persistence.storedVersion
              .isStrictlyNewerOrEqualThan(document.getVersionVector()));
      return true;
    } catch (_) {
      // `onError` has it.
      return false;
    }
  }

  /// Writes what is waiting, then lets go of everything.
  ///
  /// The storage is closed here because this registry opened it.
  ///
  /// Everything is closed even when a step fails. The first error is thrown.
  Future<void> dispose() {
    return closeAll([
      persistence.dispose,
      persistence.storage.close,
      document.dispose,
    ]);
  }
}
