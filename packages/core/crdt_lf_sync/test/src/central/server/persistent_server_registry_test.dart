// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_persistence/crdt_lf_persistence.dart';
import 'package:crdt_lf_sync/src/central/server/document_catalog.dart';
import 'package:crdt_lf_sync/src/central/server/persistent_server_registry.dart';
import 'package:persistence_conformance/persistence_conformance.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../utils/list_of.dart';
import '../../utils/original_fault.dart';
import '../../utils/slow_storage.dart';

/// No delay, so a test never waits on a timer it does not care about.
const Duration _now = Duration.zero;

/// Storages that outlive the registry holding them.
///
/// One instance per document id, handed to every registry that asks. That is
/// what a restart looks like from the registry's side: a new registry, the
/// same bytes.
class _Backend implements CRDTStorageBackend {
  final Map<String, _CountingChangeStorage> changes =
      <String, _CountingChangeStorage>{};
  final Map<String, InMemorySnapshotStorage> snapshots =
      <String, InMemorySnapshotStorage>{};
  final Map<String, PeerId> peers = <String, PeerId>{};

  /// While this is on, every batch of changes fails to be written.
  bool failChanges = false;

  /// When set, a batch of changes is written once it completes.
  Completer<void>? writeGate;

  /// While this is on, every snapshot write fails.
  bool failSnapshots = false;

  /// When set, no storage opens.
  OriginalFault? openFault;

  /// The documents whose storage was asked for.
  final List<String> opened = <String>[];

  /// When set, no storage is handed out before it completes.
  Completer<void>? openGate;

  /// What the storage of a document raises on close, by document id.
  final Map<String, OriginalFault> closeFaults = <String, OriginalFault>{};

  /// The documents whose storage was asked to close.
  final List<String> closed = <String>[];

  @override
  FutureOr<CRDTDocumentStorage> storageForDocument(String documentId) {
    openFault?.raise();
    opened.add(documentId);
    final storage = _storageOf(documentId);
    final gate = openGate;
    if (gate == null) {
      return storage;
    }
    return gate.future.then((_) => storage);
  }

  CRDTDocumentStorage _storageOf(String documentId) {
    return _FailingStorage(
      this,
      changes: changes.putIfAbsent(
        documentId,
        () => _CountingChangeStorage(InMemoryChangeStorage(documentId), this),
      ),
      snapshots: snapshots.putIfAbsent(
        documentId,
        () => _FailingSnapshotStorage(documentId, this),
      ),
    );
  }

  @override
  InMemoryPeerIdStorage peerIdStorageForDocument(String documentId) =>
      InMemoryPeerIdStorage(documentId, peers);

  @override
  Set<String> get documentIds =>
      <String>{...changes.keys, ...snapshots.keys, ...peers.keys};

  @override
  void deleteDocument(String documentId) {
    changes.remove(documentId);
    snapshots.remove(documentId);
    peers.remove(documentId);
  }

  @override
  void close() {}
}

/// A storage that fails to close when its backend says so.
class _FailingStorage extends CRDTDocumentStorage {
  _FailingStorage(
    this._backend, {
    required super.changes,
    required super.snapshots,
  });

  final _Backend _backend;

  @override
  void close() {
    _backend.closed.add(documentId);
    _backend.closeFaults[documentId]?.raise();
  }
}

/// A snapshot storage that fails while its backend says so.
class _FailingSnapshotStorage extends InMemorySnapshotStorage {
  _FailingSnapshotStorage(super.documentId, this._backend);

  final _Backend _backend;

  @override
  Future<void> saveSnapshot(Snapshot snapshot) async {
    if (_backend.failSnapshots) {
      throw StateError('disk full');
    }
    return super.saveSnapshot(snapshot);
  }
}

/// A change storage that counts the writes it is asked for.
class _CountingChangeStorage implements CRDTChangeStorage {
  _CountingChangeStorage(this._inner, this._backend);

  final CRDTChangeStorage _inner;
  final _Backend _backend;

  /// How many times [saveChanges] was called, whatever each batch held.
  int saveCalls = 0;

  @override
  String get documentId => _inner.documentId;

  @override
  FutureOr<void> saveChange(Change change) => _inner.saveChange(change);

  @override
  FutureOr<void> saveChanges(List<Change> changes) {
    saveCalls++;
    if (_backend.failChanges) {
      throw StateError('disk full');
    }
    final gate = _backend.writeGate;
    if (gate == null) {
      return _inner.saveChanges(changes);
    }
    return gate.future.then((_) => _inner.saveChanges(changes));
  }

  @override
  FutureOr<List<Change>> getChanges({
    VersionVector? newerThan,
    VersionVector? upTo,
  }) =>
      _inner.getChanges(newerThan: newerThan, upTo: upTo);

  @override
  FutureOr<bool> deleteChange(Change change) => _inner.deleteChange(change);

  @override
  FutureOr<int> deleteChanges(List<Change> changes) =>
      _inner.deleteChanges(changes);

  @override
  FutureOr<void> clear() => _inner.clear();

  @override
  FutureOr<int> get count => _inner.count;
}

/// A catalog that counts how often it is asked for its ids.
class _CountingCatalog extends InMemoryServerDocumentCatalog {
  int asks = 0;

  @override
  Future<Set<String>> get documentIds {
    asks++;
    return super.documentIds;
  }
}

/// The catalog of a backend that answers late, as a database does.
class _SlowCatalog extends BackendDocumentCatalog {
  _SlowCatalog(super.backend);

  /// When set, a read ends once it completes, with what it found before.
  Completer<void>? readGate;

  /// When set, a removal starts once it completes.
  Completer<void>? removeGate;

  @override
  Future<Set<String>> get documentIds async {
    final ids = await super.documentIds;
    await readGate?.future;
    return ids;
  }

  @override
  Future<void> remove(String documentId) async {
    await removeGate?.future;
    await super.remove(documentId);
  }
}

/// A change written by somebody else, ready to be applied.
List<Change> _authored(void Function(CRDTListHandler<String> list) edit) {
  final document = CRDTDocument(peerId: PeerId.generate());
  edit(
    listOf(document),
  );
  return document.exportChanges();
}

void main() {
  late _Backend backend;
  late InMemoryServerDocumentCatalog inMemoryCatalog;

  PersistentServerRegistry build({
    int? compactAfter,
    Duration writeDelay = _now,
    ServerDocumentCatalog? catalog,
    Duration? idleAfter,
    int keepSnapshots = 1,
    void Function(Object error, StackTrace stack)? onError,
  }) {
    return PersistentServerRegistry(
      backend: backend,
      catalog: catalog ?? inMemoryCatalog,
      writeDelay: writeDelay,
      compactAfter: compactAfter,
      idleAfter: idleAfter,
      keepSnapshots: keepSnapshots,
      onError: onError,
    );
  }

  setUp(() {
    backend = _Backend();
    inMemoryCatalog = InMemoryServerDocumentCatalog();
  });

  group('PersistentServerRegistry', () {
    test('answers null and false for a document nobody added', () async {
      final registry = build();
      addTearDown(registry.close);

      expect(await registry.hasDocument('doc'), isFalse);
      expect(await registry.getDocument('doc'), isNull);
      expect(await registry.getLatestSnapshot('doc'), isNull);
      expect(await registry.documentCount, 0);
      expect(backend.opened, isEmpty);
    });

    test('adding a document it already serves does not open it', () async {
      final registry = build();
      addTearDown(registry.close);
      await registry.addDocument('doc');
      await registry.releaseDocument('doc');

      await registry.addDocument('doc');

      expect(backend.opened, ['doc']);
    });

    test('an open document is served without asking the catalog', () async {
      final catalog = _CountingCatalog();
      final registry = build(catalog: catalog);
      addTearDown(registry.close);
      await registry.addDocument('doc');
      catalog.asks = 0;

      expect(await registry.getDocument('doc'), isNotNull);

      expect(catalog.asks, 0);
    });

    test('a burst of changes is one write, not one write each', () async {
      await fakeTime((time) async {
        const writeDelay = Duration(seconds: 1);
        final registry = time.run(() => build(writeDelay: writeDelay));
        await time.complete(() async {
          await registry.addDocument('doc');
          for (final change in _authored(
            (list) => list
              ..insert(0, 'a')
              ..insert(1, 'b')
              ..insert(2, 'c'),
          )) {
            await registry.applyChange('doc', change);
          }
        });
        await time.elapse(writeDelay ~/ 2);
        expect(backend.changes['doc']!.saveCalls, 0);

        await time.elapse(writeDelay);

        expect(backend.changes['doc']!.saveCalls, 1);
        expect(await backend.changes['doc']!.count, 3);
        await time.complete(registry.close);
      });
    });

    test('createSnapshot throws when the snapshot cannot be written', () async {
      final registry = build();
      addTearDown(() {
        backend.failSnapshots = false;
        return registry.close();
      });
      await registry.addDocument('doc');
      backend.failSnapshots = true;

      await expectLater(registry.createSnapshot('doc'), throwsStateError);
    });

    test('createSnapshot stores the snapshot before it returns', () async {
      final registry = build();
      addTearDown(registry.close);
      await registry.addDocument('doc');
      for (final change in _authored((list) => list.insert(0, 'a'))) {
        await registry.applyChange('doc', change);
      }

      final snapshot = await registry.createSnapshot('doc');

      // On the storage, not just in the document: a caller broadcasting this
      // needs it to survive a crash.
      expect(
        await backend.snapshots['doc']!.getLatestSnapshot(),
        isNotNull,
      );
      expect(await registry.getLatestSnapshot('doc'), snapshot);
    });

    test('getLatestSnapshot picks the newest, not the last written', () async {
      final registry = build();
      addTearDown(registry.close);
      await registry.addDocument('doc');
      for (final change in _authored((list) => list.insert(0, 'a'))) {
        await registry.applyChange('doc', change);
      }
      final newest = await registry.createSnapshot('doc');

      // An older snapshot written afterwards, the way an interrupted write
      // leaves one behind.
      final older = CRDTDocument(documentId: 'doc').takeSnapshot();
      backend.snapshots['doc']!.saveSnapshot(older);

      expect(await registry.getLatestSnapshot('doc'), newest);
    });

    test(
        'getLatestSnapshot holds what the document pruned, while it is written',
        () async {
      final slow = SlowStorageBackend();
      final written = Completer<void>();
      final registry = PersistentServerRegistry(
        backend: slow,
        writeDelay: _now,
      );
      addTearDown(() {
        written.complete();
        return registry.close();
      });
      await registry.addDocument('doc');
      for (final change in _authored((list) => list.insert(0, 'a'))) {
        await registry.applyChange('doc', change);
      }

      await pumpEventQueue();
      slow.before[StorageCall.saveSnapshot] = () => written.future;
      final document = (await registry.getDocument('doc'))!;
      final snapshot = document.takeSnapshot();

      expect(document.exportChanges(), isEmpty);
      expect((await registry.getLatestSnapshot('doc'))?.id, snapshot.id);
    });

    test('compactAfter snapshots and prunes on its own', () async {
      await fakeTime((time) async {
        const writeDelay = Duration(milliseconds: 50);
        final registry = time.run(
          () => build(compactAfter: 2, writeDelay: writeDelay),
        );
        final taken = <String>[];
        time.run(
          () => registry.snapshots.listen((e) => taken.add(e.documentId)),
        );
        await time.complete(() async {
          await registry.addDocument('doc');
          for (final change in _authored(
            (list) => list
              ..insert(0, 'a')
              ..insert(1, 'b')
              ..insert(2, 'c'),
          )) {
            await registry.applyChange('doc', change);
          }
        });
        expect(taken, isEmpty);

        await time.elapse(writeDelay);

        expect(taken, ['doc']);
        expect(await backend.changes['doc']!.count, 0);
        await time.complete(registry.close);
      });
    });

    test('keepSnapshots is how many snapshots stay on the storage', () async {
      final registry = build(keepSnapshots: 2);
      addTearDown(registry.close);
      await registry.addDocument('doc');

      final ids = <String>[];
      for (final change in _authored(
        (list) => list
          ..insert(0, 'a')
          ..insert(1, 'b')
          ..insert(2, 'c'),
      )) {
        await registry.applyChange('doc', change);
        ids.add((await registry.createSnapshot('doc')).id);
      }

      expect(
        backend.snapshots['doc']!.getSnapshots().map((s) => s.id),
        ids.sublist(1),
      );
    });

    test('onError gets a write that fails', () async {
      final failed = Completer<Object>();
      final registry = build(onError: (error, _) => failed.complete(error));
      addTearDown(() {
        backend.failSnapshots = false;
        return registry.close();
      });
      await registry.addDocument('doc');

      backend.failSnapshots = true;
      (await registry.getDocument('doc'))!.takeSnapshot();

      expect(
        await failed.future,
        isA<StateError>().having((e) => e.message, 'message', 'disk full'),
      );
    });

    test('reports a snapshot once it is on the storage', () async {
      final registry = build(writeDelay: const Duration(hours: 1));
      addTearDown(registry.close);
      await registry.addDocument('doc');
      for (final change in _authored((list) => list.insert(0, 'a'))) {
        await registry.applyChange('doc', change);
      }

      final stored = registry.snapshots.first.then(
        (_) => backend.snapshots['doc']!.getLatestSnapshot(),
      );

      final snapshot = (await registry.getDocument('doc'))!.takeSnapshot();

      expect(await stored, snapshot);
    });

    test('reports a refused snapshot once its version is on the storage',
        () async {
      final registry = build(writeDelay: const Duration(hours: 1));
      addTearDown(() {
        backend.failSnapshots = false;
        return registry.close();
      });
      await registry.addDocument('doc');
      for (final change in _authored((list) => list.insert(0, 'a'))) {
        await registry.applyChange('doc', change);
      }
      final taken = <String>[];
      registry.snapshots.listen((event) => taken.add(event.documentId));
      final reported = registry.snapshots.first;

      backend.failSnapshots = true;
      (await registry.getDocument('doc'))!.takeSnapshot();
      await pumpEventQueue();
      expect(taken, isEmpty);

      backend.failSnapshots = false;
      await registry.releaseDocument('doc');
      await reported;
      expect(taken, ['doc']);
    });

    test('a released document is reported again once reopened', () async {
      final registry = build();
      addTearDown(registry.close);
      await registry.addDocument('doc');

      final reported = registry.snapshots.first;

      await registry.releaseDocument('doc');
      final reopened = (await registry.getDocument('doc'))!..takeSnapshot();

      expect((await reported).documentId, 'doc');
      expect(reopened.isDisposed, isFalse);
    });

    group('a listener that reads the document of each snapshot', () {
      late PersistentServerRegistry registry;
      late List<String> reported;

      /// Opens a document whose changes only a release writes.
      Future<CRDTDocument> open({int? compactAfter}) async {
        registry = build(
          writeDelay: const Duration(hours: 1),
          compactAfter: compactAfter,
        );
        reported = [];
        registry.snapshots.listen((taken) {
          reported.add(taken.documentId);
          unawaited(registry.getDocument(taken.documentId));
        });
        await registry.addDocument('doc');
        for (final change in _authored(
          (list) => list
            ..insert(0, 'a')
            ..insert(1, 'b'),
        )) {
          await registry.applyChange('doc', change);
        }
        return (await registry.getDocument('doc'))!;
      }

      test('does not open again what a release compacts', () async {
        await open(compactAfter: 1);

        await registry.releaseDocument('doc');
        await pumpEventQueue();

        expect(await backend.snapshots['doc']!.getLatestSnapshot(), isNotNull);
        expect(backend.opened, ['doc']);

        await registry.removeDocument('doc');
        await pumpEventQueue();
        expect(await registry.hasDocument('doc'), isFalse);
        await registry.close();
      });

      test('hears of a snapshot taken right before the release', () async {
        final document = await open();

        document.takeSnapshot();
        await registry.releaseDocument('doc');
        await pumpEventQueue();

        expect(reported, ['doc']);
        await registry.close();
      });

      test('hears of the next one after a release that cannot write', () async {
        final document = await open();
        backend.failChanges = true;
        await registry.releaseDocument('doc');
        expect(document.isDisposed, isFalse);
        backend.failChanges = false;

        document.takeSnapshot();
        await pumpEventQueue();

        expect(reported, ['doc']);
        await registry.close();
      });
    });

    test('an explicit author seeds the stored id, and never beats it',
        () async {
      final chosen = PeerId.generate();
      final first = build();
      await first.addDocument('doc', author: chosen);
      expect((await first.getDocument('doc'))!.peerId, chosen);
      await first.close();

      // A second add naming somebody else must not fork the identity: the
      // document already wrote under the first one.
      final second = build();
      addTearDown(second.close);
      await second.addDocument('doc', author: PeerId.generate());

      expect((await second.getDocument('doc'))!.peerId, chosen);
    });

    test('two callers arriving together share one open', () async {
      final registry = build();
      addTearDown(registry.close);
      await registry.addDocument('doc');
      await registry.close();

      final reopened = build();
      addTearDown(reopened.close);

      final both = await Future.wait([
        reopened.getDocument('doc'),
        reopened.getDocument('doc'),
      ]);

      expect(both.first, same(both.last));
    });

    test('removeDocument forgets it, and the catalog with it', () async {
      final registry = build();
      addTearDown(registry.close);
      await registry.addDocument('doc');

      await registry.removeDocument('doc');

      expect(await registry.hasDocument('doc'), isFalse);
      expect(await inMemoryCatalog.documentIds, isEmpty);
      expect(await registry.documentCount, 0);
    });

    test('the default catalog finds the documents again after a restart',
        () async {
      final first = PersistentServerRegistry(backend: backend);
      await first.addDocument('doc');
      CRDTFugueTextHandler(
        (await first.getDocument('doc'))!,
        'text',
      ).insert(0, 'hello');
      await first.close();

      // A new registry over the same backend: nothing was written down
      // anywhere else, and it still knows what it serves.
      final second = PersistentServerRegistry(backend: backend);
      addTearDown(second.close);

      expect(await second.documentIds, {'doc'});
      expect(
        CRDTFugueTextHandler((await second.getDocument('doc'))!, 'text').value,
        'hello',
      );
    });

    test('removeDocument deletes the data when the catalog is the backend',
        () async {
      final registry = PersistentServerRegistry(backend: backend);
      addTearDown(registry.close);
      await registry.addDocument('doc');

      await registry.removeDocument('doc');

      expect(await registry.hasDocument('doc'), isFalse);
      expect(backend.documentIds, isEmpty);
    });

    group('a document being removed', () {
      late _SlowCatalog catalog;
      late PersistentServerRegistry registry;
      late Completer<void> write;

      /// Opens a document with an edit that only its last write stores, and
      /// that write waits for [write].
      Future<void> open() async {
        catalog = _SlowCatalog(backend);
        registry = build(
          catalog: catalog,
          writeDelay: const Duration(hours: 1),
        );
        await registry.addDocument('doc');
        for (final change in _authored((list) => list.insert(0, 'a'))) {
          await registry.applyChange('doc', change);
        }
        write = backend.writeGate = Completer<void>();
      }

      Future<void> expectGone() async {
        expect(await registry.hasDocument('doc'), isFalse);
        expect(await registry.getDocument('doc'), isNull);
        expect(await registry.getLatestSnapshot('doc'), isNull);
        expect(await registry.documentIds, isEmpty);
        expect(backend.opened, ['doc']);
      }

      test('exists for no lookup, until its last write and after', () async {
        await open();
        final delete = catalog.removeGate = Completer<void>();

        final removing = registry.removeDocument('doc');
        await expectGone();
        write.complete();
        await pumpEventQueue();
        await expectGone();
        delete.complete();
        await removing;
        await expectGone();
        await registry.close();
      });

      test('does not exist for a lookup that waits for a release', () async {
        await open();

        final releasing = registry.releaseDocument('doc');
        final found = registry.getDocument('doc');
        await pumpEventQueue();
        final removing = registry.removeDocument('doc');
        write.complete();
        await Future.wait([releasing, removing]);

        expect(await found, isNull);
        await expectGone();
        await registry.close();
      });

      test('does not exist for a lookup that began before', () async {
        await open();
        write.complete();
        await registry.releaseDocument('doc');
        final read = catalog.readGate = Completer<void>();

        final found = registry.getDocument('doc');
        await pumpEventQueue();
        await registry.removeDocument('doc');
        read.complete();

        expect(await found, isNull);
        await expectGone();
        await registry.close();
      });

      test('starts again empty when it is added meanwhile', () async {
        await open();
        final removing = registry.removeDocument('doc');
        final adding = registry.addDocument('doc');
        await pumpEventQueue();
        expect(await registry.hasDocument('doc'), isFalse);

        backend.writeGate = null;
        write.complete();
        await Future.wait([removing, adding]);

        final document = (await registry.getDocument('doc'))!;
        expect(document.isDisposed, isFalse);
        expect(document.exportChanges(), isEmpty);
        expect(await registry.documentIds, {'doc'});
        await registry.close();
      });

      test('goes once when it is removed twice', () async {
        await open();
        final removals = [
          registry.removeDocument('doc'),
          registry.removeDocument('doc'),
        ];
        write.complete();
        await Future.wait(removals);

        await expectGone();
        expect(backend.closed, ['doc']);
        await registry.close();
      });

      test('exists again when the removal fails', () async {
        await open();
        final fault = backend.closeFaults['doc'] = OriginalFault();
        final removing = expectLater(
          registry.removeDocument('doc'),
          throwsA(same(fault.error)),
        );
        expect(await registry.hasDocument('doc'), isFalse);
        write.complete();
        await removing;
        backend.closeFaults.clear();

        expect(await registry.documentIds, {'doc'});
        final document = (await registry.getDocument('doc'))!;
        expect(document.exportChanges(), hasLength(1));
        await registry.close();
      });

      test('is gone once close ends', () async {
        await open();
        final delete = catalog.removeGate = Completer<void>();
        final removing = registry.removeDocument('doc');
        var isClosed = false;
        final closing = registry.close().then((_) => isClosed = true);
        write.complete();
        await pumpEventQueue();
        expect(isClosed, isFalse);
        delete.complete();
        await closing;

        expect(await registry.documentIds, isEmpty);
        await removing;
      });
    });

    test('releaseDocument writes what is waiting and keeps serving the id',
        () async {
      final registry = build(writeDelay: const Duration(seconds: 5));
      addTearDown(registry.close);
      await registry.addDocument('doc');
      final document = (await registry.getDocument('doc'))!;
      CRDTFugueTextHandler(document, 'text').insert(0, 'hello');

      // The write delay has not run out, so nothing is on the disk yet.
      expect(backend.changes['doc']!.saveCalls, 0);

      await registry.releaseDocument('doc');

      expect(backend.changes['doc']!.saveCalls, 1);
      expect(document.isDisposed, isTrue);
      expect(
        await registry.hasDocument('doc'),
        isTrue,
        reason: 'released is not removed: the document is still served',
      );

      final again = (await registry.getDocument('doc'))!;
      expect(again, isNot(same(document)));
      expect(CRDTFugueTextHandler(again, 'text').value, 'hello');
    });

    test('releasing a document nobody opened is not an error', () async {
      final registry = build();
      addTearDown(registry.close);

      await registry.releaseDocument('never-opened');
    });

    test('a second release waits for the first one, and fails with it',
        () async {
      final registry = build();
      addTearDown(registry.close);
      await registry.addDocument('doc');
      final fault = backend.closeFaults['doc'] = OriginalFault();

      final first = expectLater(
        registry.releaseDocument('doc'),
        throwsA(same(fault.error)),
      );
      final second = expectLater(
        registry.releaseDocument('doc'),
        throwsA(same(fault.error)),
      );

      await Future.wait([first, second]);
    });

    group('a release that cannot write', () {
      late List<Object> errors;
      late PersistentServerRegistry registry;
      late CRDTDocument document;
      late CRDTFugueTextHandler text;

      /// Opens a document with an edit that only a flush writes.
      Future<void> open({Duration? idleAfter}) async {
        errors = [];
        registry = build(
          writeDelay: const Duration(hours: 1),
          idleAfter: idleAfter,
          onError: (error, _) => errors.add(error),
        );
        await registry.addDocument('doc');
        document = (await registry.getDocument('doc'))!;
        text = CRDTFugueTextHandler(document, 'text')..insert(0, 'a');
        backend.failChanges = true;
      }

      Future<String> stored() async {
        final restarted = build();
        addTearDown(restarted.close);
        final document = (await restarted.getDocument('doc'))!;
        return CRDTFugueTextHandler(document, 'text').value;
      }

      test('keeps the document open, and the next one tries again', () async {
        await open();

        final releases = [
          registry.releaseDocument('doc'),
          registry.releaseDocument('doc'),
        ];
        final asked = registry.getDocument('doc');
        await Future.wait(releases);

        expect(errors, hasLength(1));
        expect(await asked, same(document));
        expect(document.isDisposed, isFalse);
        expect(backend.closed, isEmpty);

        backend.failChanges = false;
        await registry.releaseDocument('doc');
        expect(document.isDisposed, isTrue);
        expect(await stored(), 'a');
        await registry.close();
      });

      test('loses no edit that its author pruned meanwhile', () async {
        await open();
        final author = CRDTDocument(peerId: PeerId.generate())
          ..importChanges(document.exportChanges());
        final written = CRDTFugueTextHandler(author, 'text')..insert(1, 'b');
        await registry.applyChange('doc', author.exportChanges().last);

        await registry.releaseDocument('doc');
        author.takeSnapshot();
        // It does not name the edit before it: that one is pruned.
        written.insert(2, 'c');
        await registry.applyChange('doc', author.exportChanges().single);

        backend.failChanges = false;
        await registry.releaseDocument('doc');
        expect(await stored(), 'abc');
        await registry.close();
      });

      test('keeps an edit made while it writes', () async {
        await open();
        final gate = backend.writeGate = Completer<void>();
        backend.failChanges = false;

        final releasing = registry.releaseDocument('doc');
        await pumpEventQueue();
        text.insert(1, 'b');
        await pumpEventQueue();
        backend.failChanges = true;
        gate.complete();
        await releasing;

        expect(document.isDisposed, isFalse);
        backend.failChanges = false;
        await registry.releaseDocument('doc');
        expect(document.isDisposed, isTrue);
        expect(await stored(), 'ab');
        await registry.close();
      });

      test('starts the countdown of idleAfter again', () async {
        const idleAfter = Duration(minutes: 1);
        await fakeTime((time) async {
          await time.complete(() => open(idleAfter: idleAfter));
          await time.elapse(idleAfter * 1.5);
          expect(errors, isNotEmpty);
          expect(document.isDisposed, isFalse);

          backend.failChanges = false;
          await time.elapse(idleAfter);
          expect(document.isDisposed, isTrue);
          await time.complete(registry.close);
        });
      });

      test('does not keep the document from close or removeDocument', () async {
        await open();
        final releasing = registry.releaseDocument('doc');
        await registry.close();
        await releasing;
        expect(document.isDisposed, isTrue);
        expect(backend.closed, ['doc']);

        backend = _Backend();
        await open();
        final released = registry.releaseDocument('doc');
        await registry.removeDocument('doc');
        await released;
        expect(document.isDisposed, isTrue);
        expect(await registry.hasDocument('doc'), isFalse);
        await registry.close();
      });
    });

    test('close reports a running release that fails', () async {
      final errors = <Object>[];
      final registry = build(onError: (error, _) => errors.add(error));
      await registry.addDocument('doc');
      final fault = backend.closeFaults['doc'] = OriginalFault();

      final releasing = expectLater(
        registry.releaseDocument('doc'),
        throwsA(same(fault.error)),
      );
      await registry.close();
      await releasing;

      expect(errors, [same(fault.error)]);
    });

    test('close waits for a document that is being opened', () async {
      final registry = build();
      await registry.addDocument('doc');
      await registry.releaseDocument('doc');
      backend.closed.clear();
      final gate = backend.openGate = Completer<void>();
      final opening = registry.getDocument('doc');
      await pumpEventQueue();

      final closing = registry.close();
      gate.complete();
      await closing;

      expect(backend.closed, ['doc']);
      expect((await opening)!.isDisposed, isTrue);
    });

    test('a release or a close leaves no idle timer behind', () async {
      await fakeTime((time) async {
        final registry = time.run(
          () => build(idleAfter: const Duration(hours: 1)),
        );
        await time.complete(() async {
          await registry.addDocument('doc');
          await registry.releaseDocument('doc');
        });
        expect(time.async.pendingTimers, isEmpty);

        await time.complete(() => registry.addDocument('other'));
        expect(time.async.pendingTimers, hasLength(1));

        await time.complete(registry.close);
        expect(time.async.pendingTimers, isEmpty);
      });
    });

    group('idleAfter', () {
      const idleAfter = Duration(milliseconds: 200);

      Future<(PersistentServerRegistry, CRDTDocument)> open(FakeTime time) {
        return time.complete(() async {
          final registry = build(idleAfter: idleAfter);
          await registry.addDocument('doc');
          return (registry, (await registry.getDocument('doc'))!);
        });
      }

      test('releases a document nothing asked for', () async {
        await fakeTime((time) async {
          final (registry, document) = await open(time);
          time.run(
            () => CRDTFugueTextHandler(document, 'text').insert(0, 'hello'),
          );

          await time.elapse(idleAfter ~/ 2);
          expect(document.isDisposed, isFalse);

          await time.elapse(idleAfter);
          expect(document.isDisposed, isTrue);

          final again = await time.complete(() => registry.getDocument('doc'));
          expect(CRDTFugueTextHandler(again!, 'text').value, 'hello');
          await time.complete(registry.close);
        });
      });

      test('reports a release that fails', () async {
        await fakeTime((time) async {
          final errors = <Object>[];
          final registry = time.run(
            () => build(
              idleAfter: idleAfter,
              onError: (error, _) => errors.add(error),
            ),
          );
          final fault = backend.closeFaults['doc'] = OriginalFault();
          await time.complete(() => registry.addDocument('doc'));

          await time.elapse(idleAfter * 2);

          expect(errors, [same(fault.error)]);
          await time.complete(registry.close);
        });
      });

      test('counts again from every ask', () async {
        await fakeTime((time) async {
          final (registry, document) = await open(time);

          for (var i = 0; i < 4; i++) {
            await time.elapse(idleAfter ~/ 2);
            await time.complete(() => registry.getDocument('doc'));
          }
          expect(document.isDisposed, isFalse);

          await time.elapse(idleAfter * 2);
          expect(document.isDisposed, isTrue);
          await time.complete(registry.close);
        });
      });
    });

    test('a failed open is tried again on the next ask', () async {
      final registry = build();
      addTearDown(registry.close);
      await registry.addDocument('doc');
      await registry.releaseDocument('doc');

      final fault = backend.openFault = OriginalFault();
      await expectLater(
        registry.getDocument('doc'),
        throwsA(same(fault.error)),
      );

      backend.openFault = null;
      expect(await registry.getDocument('doc'), isA<CRDTDocument>());
    });

    test('a closed registry refuses to open anything', () async {
      final registry = build();
      await registry.addDocument('doc');
      await registry.close();

      await expectLater(registry.getDocument('doc'), throwsStateError);
      await expectLater(registry.addDocument('other'), throwsStateError);
    });

    // The bug this pins: `close` took one pass over what was open, so a
    // release still writing was neither waited for nor reported.
    test('close waits for a release that is still running', () async {
      // Only the release writes the change.
      final registry = build(writeDelay: const Duration(hours: 1));
      await registry.addDocument('doc');
      for (final change in _authored((list) => list.insert(0, 'a'))) {
        await registry.applyChange('doc', change);
      }

      final releasing = registry.releaseDocument('doc');
      await registry.close();

      expect(await backend.changes['doc']!.count, 1);
      await releasing;
    });

    test('close goes on after a document that fails, and reports it', () async {
      final errors = <Object>[];
      final registry = build(
        writeDelay: const Duration(hours: 1),
        onError: (error, _) => errors.add(error),
      );
      for (final id in ['broken', 'healthy']) {
        await registry.addDocument(id);
        for (final change in _authored((list) => list.insert(0, 'a'))) {
          await registry.applyChange(id, change);
        }
      }
      final broken = (await registry.getDocument('broken'))!;
      final healthy = (await registry.getDocument('healthy'))!;
      final fault = backend.closeFaults['broken'] = OriginalFault();

      await registry.close();

      expect(errors, [same(fault.error)]);
      expect(await backend.changes['healthy']!.count, 1);
      expect(healthy.isDisposed, isTrue);
      expect(broken.isDisposed, isTrue);
    });

    test('releaseDocument closes a document whose storage fails to close',
        () async {
      final registry = build();
      addTearDown(registry.close);
      await registry.addDocument('doc');
      final document = (await registry.getDocument('doc'))!;
      final fault = backend.closeFaults['doc'] = OriginalFault();

      await expectLater(
        registry.releaseDocument('doc'),
        throwsA(same(fault.error)),
      );

      expect(document.isDisposed, isTrue);
    });

    test('a remove whose last write throws still closes all, and is the error',
        () async {
      // An `onError` that throws is how a failed write leaves the persistence.
      final first = OriginalFault();
      var raised = false;
      final registry = build(
        writeDelay: const Duration(hours: 1),
        onError: (_, __) {
          if (!raised) {
            raised = true;
            first.raise();
          }
        },
      );
      addTearDown(registry.close);
      await registry.addDocument('doc');
      for (final change in _authored((list) => list.insert(0, 'a'))) {
        await registry.applyChange('doc', change);
      }
      final document = (await registry.getDocument('doc'))!;
      backend
        ..failChanges = true
        ..closeFaults['doc'] = OriginalFault();

      await expectLater(
        registry.removeDocument('doc'),
        throwsA(same(first.error)),
      );

      expect(backend.closed, ['doc']);
      expect(document.isDisposed, isTrue);
    });

    // The bug this pins: `releaseDocument` dropped the id from the open map
    // before the flush, so an open arriving during it installed a new entry
    // whose storage the release then closed.
    test('releasing while the same document is being opened is serialised',
        () async {
      final registry = build();
      addTearDown(registry.close);
      await registry.addDocument('doc');

      final releasing = registry.releaseDocument('doc');
      final reopening = registry.getDocument('doc');
      await releasing;

      final document = await reopening;
      expect(document, isNotNull);
      expect(
        document!.isDisposed,
        isFalse,
        reason: 'the reopened document must not be closed under the caller',
      );
    });

    test('a document asked for during a release that fails opens again',
        () async {
      final registry = build();
      addTearDown(registry.close);
      await registry.addDocument('doc');
      for (final change in _authored((list) => list.insert(0, 'a'))) {
        await registry.applyChange('doc', change);
      }
      final released = await registry.getDocument('doc');
      final fault = backend.closeFaults['doc'] = OriginalFault();

      final releasing = expectLater(
        registry.releaseDocument('doc'),
        throwsA(same(fault.error)),
      );
      final document = await registry.getDocument('doc');
      await releasing;

      expect(document, isNot(same(released)));
      expect(document!.isDisposed, isFalse);
      expect(document.exportChanges(), hasLength(1));
      backend.closeFaults.clear();
    });
  });
}
