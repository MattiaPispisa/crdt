// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_persistence/crdt_lf_persistence.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_lf_sync/replica.dart';
import 'package:persistence_conformance/persistence_conformance.dart';
import 'package:test/test.dart';

import '../../utils/in_memory_transport.dart';
import '../../utils/mock_session_client.dart';

/// Storages that outlive the replicas opening them, and a log of what gets
/// closed.
class _Backend extends InMemoryStorageBackend {
  _Backend(this.log);

  final List<String> log;

  final Map<String, _Storage> _storages = <String, _Storage>{};

  /// Fails the open after the document is built, as a restore that fails.
  bool fails = false;

  /// Thrown by [close].
  Error? closeFault;

  @override
  _Storage storageForDocument(String documentId) {
    if (fails) {
      throw StateError('corrupt');
    }
    return _storages.putIfAbsent(documentId, () => _Storage(documentId, log));
  }

  @override
  void close() {
    log.add('backend');
    if (closeFault case final fault?) {
      throw fault;
    }
  }
}

/// A storage that says, when it is closed, whether anything reached it.
class _Storage extends InMemoryDocumentStorage {
  _Storage(super.documentId, this.log);

  final List<String> log;

  /// Fails every write of a change.
  bool isFull = false;

  /// Thrown by [close].
  Error? closeFault;

  @override
  CRDTChangeStorage get changes =>
      isFull ? _FullChangeStorage(super.changes.documentId) : super.changes;

  // `this.` on purpose: without it `isNotEmpty` is the matcher of
  // package:test, which wins over an inherited getter.
  @override
  void close() {
    log.add(this.isNotEmpty ? 'storage (written)' : 'storage (empty)');
    if (closeFault case final fault?) {
      throw fault;
    }
  }
}

class _FullChangeStorage extends InMemoryChangeStorage {
  _FullChangeStorage(super.documentId);

  @override
  void saveChanges(List<Change> changes) => throw StateError('disk full');
}

class _Client extends MockCRDTSessionClient {
  _Client(CRDTDocument document, this.log)
      : super(document: document, author: document.peerId);

  final List<String> log;

  /// Thrown by [dispose].
  Error? disposeFault;

  @override
  void dispose() {
    log.add('client');
    super.dispose();
    if (disposeFault case final fault?) {
      throw fault;
    }
  }
}

/// A client that implements only [CRDTSyncClient], and logs its calls.
class _InterfaceClient implements CRDTSyncClient {
  _InterfaceClient(this.document, this.log);

  @override
  final CRDTDocument document;

  final List<String> log;

  /// When set, [connect] waits for it.
  Completer<void>? network;

  @override
  ConnectionStatus connectionStatusValue = ConnectionStatus.disconnected;

  @override
  Stream<ConnectionStatus> get connectionStatus => const Stream.empty();

  @override
  Stream<SyncFault> get faults => const Stream.empty();

  @override
  SyncFault? get lastFault => null;

  @override
  SyncIncompatibility? get incompatibility => null;

  @override
  Future<bool> connect() async {
    log.add('connect');
    await network?.future;
    connectionStatusValue = ConnectionStatus.connected;
    return true;
  }

  @override
  Future<void> disconnect() async => log.add('disconnect');

  @override
  void dispose() => log.add('client');
}

CRDTFugueTextHandler _textOf(CRDTDocument document) {
  return document.handler(CRDTFugueTextHandler.spec, 'text');
}

void main() {
  group('CRDTReplica', () {
    late List<String> log;
    late _Backend backend;

    setUp(() {
      log = <String>[];
      backend = _Backend(log);
    });

    test('keeps a document without storage or sync in memory', () async {
      CRDTDocument? opened;
      final replica = await CRDTReplica.open(
        documentId: 'doc',
        onDocument: (document) => opened = document,
      );

      expect(opened, same(replica.document));
      expect(replica.document.documentId, 'doc');
      expect(replica.persistence, isNull);
      expect(replica.client, isNull);

      await replica.close();
      expect(replica.document.isDisposed, isTrue);
    });

    test('restores the last edit of an earlier replica, under its peer id',
        () async {
      final first = await CRDTReplica.open(
        documentId: 'doc',
        storage: () => backend,
        ownsStorage: false,
      );
      _textOf(first.document).insert(0, 'hello');
      // Right after the edit, well inside the write delay: only the flush of
      // `close` can have written it.
      await first.close();

      final second = await CRDTReplica.open(
        documentId: 'doc',
        storage: () => backend,
        ownsStorage: false,
        // A handler opened before the restore still shows what it restored.
        onDocument: _textOf,
      );

      expect(_textOf(second.document).value, 'hello');
      expect(second.document.peerId, first.document.peerId);

      await second.close();
      expect(log, isNot(contains('backend')));
    });

    test('builds the client on the restored document, then connects it',
        () async {
      final seed = await CRDTReplica.open(
        documentId: 'doc',
        storage: () => backend,
        ownsStorage: false,
      );
      _textOf(seed.document).insert(0, 'written offline');
      await seed.close();

      String? textSeenByClient;
      final replica = await CRDTReplica.open(
        documentId: 'doc',
        storage: () => backend,
        sync: (document) {
          textSeenByClient = _textOf(document).value;
          return _Client(document, log);
        },
      );
      await pumpEventQueue();

      expect(textSeenByClient, 'written offline');
      expect(replica.client!.document, same(replica.document));
      expect(
        replica.client!.connectionStatusValue,
        ConnectionStatus.connected,
      );

      await replica.close();
    });

    test('closes the client, then writes, then closes the storage', () async {
      final replica = await CRDTReplica.open(
        documentId: 'doc',
        storage: () => backend,
        sync: (document) => _Client(document, log),
      );
      _textOf(replica.document).insert(0, 'last words');

      await Future.wait([replica.close(), replica.close()]);

      expect(log, ['client', 'storage (written)', 'backend']);
      expect(replica.document.isDisposed, isTrue);
      expect(replica.isClosed, isTrue);
    });

    for (final (outcome, onStorageError, closed)
        in <(String, void Function(Object), Matcher)>[
      ('is reported', (_) {}, completes),
      (
        'that onStorageError throws is rethrown',
        (error) => throw StateError('$error'),
        throwsStateError
      ),
    ]) {
      test('a last write that fails $outcome, and everything is closed',
          () async {
        final errors = <Object>[];
        final replica = await CRDTReplica.open(
          documentId: 'doc',
          storage: () => backend,
          sync: (document) => _Client(document, log),
          onStorageError: (error, _) {
            errors.add(error);
            onStorageError(error);
          },
        );
        backend.storageForDocument('doc').isFull = true;
        _textOf(replica.document).insert(0, 'last words');

        await expectLater(replica.close(), closed);

        expect(errors, [isA<StateError>()]);
        expect(log, ['client', 'storage (empty)', 'backend']);
        expect(replica.document.isDisposed, isTrue);
      });
    }

    for (final (name, ownsStorage, closed) in [
      ('closes its own backend', true, ['storage (empty)', 'backend']),
      ('leaves open a backend it does not own', false, ['storage (empty)']),
    ]) {
      test('$name when the storage fails to close', () async {
        final replica = await CRDTReplica.open(
          documentId: 'doc',
          storage: () => backend,
          ownsStorage: ownsStorage,
        );
        backend.storageForDocument('doc').closeFault = StateError('locked');
        backend.closeFault = ArgumentError('backend');

        await expectLater(replica.close(), throwsStateError);

        expect(log, closed);
        expect(replica.document.isDisposed, isTrue);
      });
    }

    test('closes everything and throws the first error when several fail',
        () async {
      final replica = await CRDTReplica.open(
        documentId: 'doc',
        storage: () => backend,
        sync: (document) => _Client(document, log),
        onStorageError: (_, __) => throw UnsupportedError('last write'),
      );
      backend.storageForDocument('doc')
        ..isFull = true
        ..closeFault = StateError('locked');
      backend.closeFault = ArgumentError('backend');
      _textOf(replica.document).insert(0, 'last words');

      await expectLater(replica.close(), throwsUnsupportedError);

      expect(log, ['client', 'storage (empty)', 'backend']);
      expect(replica.document.isDisposed, isTrue);
    });

    test('closes the rest when the client fails to dispose', () async {
      final replica = await CRDTReplica.open(
        documentId: 'doc',
        storage: () => backend,
        sync: (document) =>
            _Client(document, log)..disposeFault = StateError('socket'),
      );
      _textOf(replica.document).insert(0, 'last words');

      await expectLater(replica.close(), throwsStateError);

      expect(log, ['client', 'storage (written)', 'backend']);
      expect(replica.document.isDisposed, isTrue);
    });

    test('goes on in memory when the storage fails and onStorageError is set',
        () async {
      final errors = <Object>[];
      final replica = await CRDTReplica.open(
        documentId: 'doc',
        storage: () => throw StateError('disk full'),
        onStorageError: (error, _) => errors.add(error),
      );

      expect(errors, [isA<StateError>()]);
      expect(replica.persistence, isNull);
      _textOf(replica.document).insert(0, 'still editable');
      expect(_textOf(replica.document).value, 'still editable');

      await replica.close();
    });

    test('runs onDocument again on the in-memory document of a failed restore',
        () async {
      backend.fails = true;
      final documents = <CRDTDocument>[];
      final replica = await CRDTReplica.open(
        documentId: 'doc',
        storage: () => backend,
        onDocument: documents.add,
        onStorageError: (_, __) {},
      );

      expect(documents, hasLength(2));
      expect(documents.first.isDisposed, isTrue);
      expect(documents.last, same(replica.document));

      await replica.close();
    });

    test('rethrows an error of onDocument, even with onStorageError', () async {
      final errors = <Object>[];
      await expectLater(
        CRDTReplica.open(
          documentId: 'doc',
          storage: () => backend,
          onDocument: (_) => throw ArgumentError('bad setup'),
          onStorageError: (error, _) => errors.add(error),
        ),
        throwsArgumentError,
      );

      expect(errors, isEmpty);
      expect(log, ['backend']);
    });

    test('rethrows a storage failure without onStorageError', () {
      expect(
        CRDTReplica.open(
          documentId: 'doc',
          storage: () => throw StateError('disk full'),
        ),
        throwsStateError,
      );
    });

    test('infers the client type from sync', () async {
      final connector = InMemoryConnector(accept: (_) {})..reachable = false;
      final replica = await CRDTReplica.open(
        documentId: 'doc',
        sync: (document) => TransportCentralClient(
          connector: connector,
          document: document,
          author: document.peerId,
        ),
      );

      expect(replica, isA<CRDTReplica<TransportCentralClient>>());
      // Compiles only with the concrete type: `author` is not on the
      // interface.
      expect(replica.client!.author, replica.document.peerId);

      await replica.close();
    });

    test('syncs through a client that implements only the interface', () async {
      final replica = await CRDTReplica.open(
        documentId: 'doc',
        storage: () => backend,
        sync: (document) => _InterfaceClient(document, log),
      );
      _textOf(replica.document).insert(0, 'last words');
      await pumpEventQueue();

      expect(replica.client!.connectionStatusValue, ConnectionStatus.connected);

      await replica.close();
      expect(log, ['connect', 'client', 'storage (written)', 'backend']);
    });

    test('opens without waiting for the network', () async {
      CRDTReplica<_InterfaceClient>? replica;
      unawaited(
        CRDTReplica.open(
          documentId: 'doc',
          sync: (document) =>
              _InterfaceClient(document, log)..network = Completer<void>(),
        ).then((opened) => replica = opened),
      );
      await pumpEventQueue();

      expect(log, ['connect']);
      expect(replica, isNotNull);

      await replica!.close();
    });

    test('closes what it opened when the client cannot be built', () async {
      await expectLater(
        CRDTReplica.open(
          documentId: 'doc',
          storage: () => backend,
          sync: (_) => throw StateError('bad url'),
        ),
        throwsStateError,
      );

      expect(log, ['storage (empty)', 'backend']);
    });

    test('closes the backend when the failed open cannot close the storage',
        () async {
      backend.storageForDocument('doc').closeFault = StateError('locked');

      await expectLater(
        CRDTReplica.open(
          documentId: 'doc',
          storage: () => backend,
          sync: (_) => throw ArgumentError('bad url'),
        ),
        // The error of the close takes the place of the client's.
        throwsStateError,
      );

      expect(log, ['storage (empty)', 'backend']);
    });
  });
}
