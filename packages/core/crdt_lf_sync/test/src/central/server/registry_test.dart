// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/server/in_memory_server_registry.dart';
import 'package:crdt_lf_sync/src/central/server/persistent_server_registry.dart';
import 'package:crdt_lf_sync/src/central/server/registry.dart';
import 'package:persistence_conformance/persistence_conformance.dart';
import 'package:test/test.dart';

import '../../utils/failing_document.dart';
import '../../utils/list_of.dart';
import '../../utils/original_fault.dart';

void main() {
  _registryContract(
    'InMemoryCRDTServerRegistry',
    InMemoryCRDTServerRegistry.new,
  );
  _registryContract(
    'PersistentServerRegistry',
    () => PersistentServerRegistry(backend: InMemoryStorageBackend()),
  );

  group('CRDTServerRegistryDocuments', () {
    test('applyChange lets the error of the document pass', () async {
      final author = CRDTDocument();
      CRDTFugueTextHandler(author, 'text').insert(0, 'x');
      final fault = OriginalFault();
      final registry = InMemoryCRDTServerRegistry(
        documents: {'doc': FailingDocument(fault)},
      );

      await expectLater(
        registry.applyChange('doc', author.exportChanges().single),
        throwsA(same(fault.error)),
      );
    });
  });

  group('DocumentSnapshotFeed', () {
    late DocumentSnapshotFeed feed;
    late List<ServerSnapshot> seen;
    late List<ServerSnapshot> taken;

    setUp(() {
      seen = [];
      taken = [];
      feed = DocumentSnapshotFeed()..snapshots.listen(taken.add);
    });

    tearDown(() => feed.close());

    test('reports tracked documents only once started', () async {
      final document = CRDTDocument(documentId: 'doc');
      feed.track('doc', document);

      document.takeSnapshot();
      await pumpEventQueue();
      expect(taken, isEmpty);

      feed.start(onSnapshot: seen.add);
      final snapshot = document.takeSnapshot();
      await pumpEventQueue();

      expect(taken, [(documentId: 'doc', snapshot: snapshot)]);
      expect(seen, taken);
    });

    test('reports a snapshot once onSnapshot completes, in order', () async {
      final stored = Completer<void>();
      final document = CRDTDocument(documentId: 'doc');
      var calls = 0;
      feed
        ..track('doc', document)
        ..start(onSnapshot: (_) => calls++ == 0 ? stored.future : null);

      final first = document.takeSnapshot();
      final second = document.takeSnapshot();
      await pumpEventQueue();
      expect(taken, isEmpty);

      stored.complete();
      await pumpEventQueue();

      expect(taken.map((event) => event.snapshot), [first, second]);
    });

    test('drops a snapshot onSnapshot fails on, and reports the next',
        () async {
      final document = CRDTDocument(documentId: 'doc');
      var calls = 0;
      feed
        ..track('doc', document)
        ..start(
          onSnapshot: (_) {
            if (calls++ == 0) {
              throw StateError('disk full');
            }
          },
        );
      final reported = feed.snapshots.first;

      document.takeSnapshot();
      final second = document.takeSnapshot();

      expect((await reported).snapshot, second);
      expect(taken.single.snapshot, second);
    });

    test('watches a document tracked after start at once', () async {
      feed.start();
      final document = CRDTDocument(documentId: 'doc');
      feed.track('doc', document);

      document.takeSnapshot();
      await pumpEventQueue();

      expect(taken, hasLength(1));
    });

    test('a second start and a second track add no watcher', () async {
      final document = CRDTDocument(documentId: 'doc');
      final late = <ServerSnapshot>[];
      feed
        ..track('doc', document)
        ..start(onSnapshot: seen.add)
        ..start(onSnapshot: late.add)
        ..track('doc', document);

      document.takeSnapshot();
      await pumpEventQueue();

      expect(taken, hasLength(1));
      expect(seen, taken);
      expect(late, isEmpty);
    });

    test('a document untracked before start is not watched', () async {
      final document = _WatchedDocument();
      feed.track('doc', document);
      await feed.untrack('doc');
      feed.start();

      expect(document.watchers, 0);
    });

    test('stops reporting an untracked document', () async {
      final document = CRDTDocument(documentId: 'doc');
      feed
        ..track('doc', document)
        ..start();

      await feed.untrack('doc');
      document.takeSnapshot();
      await pumpEventQueue();

      expect(taken, isEmpty);
    });

    test('close ends the stream and every watcher', () async {
      final done = feed.snapshots.toList();
      final document = _WatchedDocument();
      feed
        ..track('doc', document)
        ..start();
      expect(document.watchers, 1);

      await feed.close();

      expect(document.watchers, 0);
      expect(await done, isEmpty);
    });

    test('watches no document tracked after close', () async {
      feed.start();
      await feed.close();
      final document = _WatchedDocument();

      feed.track('doc', document);

      expect(document.watchers, 0);
    });
  });
}

/// A document that counts who listens to its events.
class _WatchedDocument extends CRDTDocument {
  _WatchedDocument() : super(documentId: 'doc');

  int watchers = 0;

  @override
  Stream<CRDTDocumentEvent> get events {
    final source = super.events;
    late final StreamSubscription<CRDTDocumentEvent> subscription;
    late final StreamController<CRDTDocumentEvent> controller;
    controller = StreamController<CRDTDocumentEvent>(
      sync: true,
      onListen: () {
        watchers++;
        subscription = source.listen(controller.add);
      },
      onCancel: () {
        watchers--;
        return subscription.cancel();
      },
    );
    return controller.stream;
  }
}

/// What every [CRDTServerRegistry] of this package does.
void _registryContract(String name, CRDTServerRegistry Function() build) {
  group('The registry contract, on $name', () {
    late CRDTServerRegistry registry;
    late List<Change> changes;

    // Two changes, the second depends on the first.
    setUp(() {
      registry = build();
      final author = CRDTDocument(peerId: PeerId.generate());
      listOf(author)
        ..insert(0, 'a')
        ..insert(1, 'b');
      changes = author.exportChanges();
    });

    tearDown(() => registry.close());

    test('addDocument twice keeps the first document', () async {
      await registry.addDocument('doc');
      final first = await registry.getDocument('doc');
      await registry.applyChange('doc', changes.first);
      await registry.addDocument('doc', author: PeerId.generate());

      final document = await registry.getDocument('doc');
      expect(document, same(first));
      expect(document!.exportChanges(), hasLength(1));
      expect(await registry.documentCount, 1);
    });

    test('addDocument writes under the author it is given', () async {
      final author = PeerId.generate();

      await registry.addDocument('doc', author: author);

      expect((await registry.getDocument('doc'))!.peerId, author);
    });

    test('getLatestSnapshot is the one createSnapshot took', () async {
      await registry.addDocument('doc');
      await registry.applyChange('doc', changes.first);
      expect(await registry.getLatestSnapshot('doc'), isNull);

      final snapshot = await registry.createSnapshot('doc');

      expect((await registry.getLatestSnapshot('doc'))!.id, snapshot.id);
    });

    test('removeDocument forgets the document and its snapshot', () async {
      await registry.addDocument('doc');
      await registry.applyChange('doc', changes.first);
      await registry.createSnapshot('doc');

      await registry.removeDocument('doc');

      expect(await registry.hasDocument('doc'), isFalse);
      expect(await registry.getDocument('doc'), isNull);
      expect(await registry.getLatestSnapshot('doc'), isNull);
      expect(await registry.documentCount, 0);
    });

    test('close ends the snapshots stream', () async {
      final ended = expectLater(registry.snapshots, emitsDone);

      await registry.close();

      await ended;
    });

    test('createSnapshot throws for an unknown document', () async {
      await expectLater(
        registry.createSnapshot('missing'),
        throwsArgumentError,
      );
    });

    test('applyChange throws for an unknown document', () async {
      await expectLater(
        registry.applyChange('missing', changes.first),
        throwsArgumentError,
      );
    });

    test('applyChange says whether the change is new', () async {
      await registry.addDocument('doc');

      expect(await registry.applyChange('doc', changes.first), isTrue);
      expect(await registry.applyChange('doc', changes.first), isFalse);
    });

    test('applyChange says false for a change a snapshot covers', () async {
      await registry.addDocument('doc');
      final document = (await registry.getDocument('doc'))!;
      final counter = CRDTPNCounterHandler(document, 'n', handlerType: 'n');
      final author = CRDTDocument(peerId: PeerId.generate());
      CRDTPNCounterHandler(author, 'n', handlerType: 'n').increment();
      final change = author.exportChanges().single;
      await registry.applyChange('doc', change);
      await registry.createSnapshot('doc');

      expect(await registry.applyChange('doc', change), isFalse);
      expect(counter.value.units, 1);
      expect(document.exportChanges(), isEmpty);
    });

    // The server asks the client for a re-sync on this error.
    test('applyChange throws on a missing dependency', () async {
      await registry.addDocument('doc');

      await expectLater(
        registry.applyChange('doc', changes.last),
        throwsA(isA<CausallyNotReadyException>()),
      );
    });
  });
}
