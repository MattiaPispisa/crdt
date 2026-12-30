// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/server/in_memory_server_registry.dart';
import 'package:hlc_dart/hlc_dart.dart';
import 'package:test/test.dart';

void main() {
  group('InMemoryCRDTServerRegistry', () {
    late InMemoryCRDTServerRegistry registry;

    setUp(() {
      registry = InMemoryCRDTServerRegistry();
    });

    test('adds, gets, checks and counts documents', () async {
      expect(await registry.hasDocument('doc'), isFalse);
      expect(await registry.getDocument('doc'), isNull);
      expect(await registry.documentCount, 0);

      await registry.addDocument('doc');

      expect(await registry.hasDocument('doc'), isTrue);
      expect(await registry.getDocument('doc'), isA<CRDTDocument>());
      expect(await registry.documentCount, 1);
      expect(await registry.documentIds, {'doc'});
    });

    test('builds each document under its own id', () async {
      await registry.addDocument('doc');

      expect((await registry.getDocument('doc'))!.documentId, 'doc');
    });

    test('reports the snapshots its documents take, until removed', () async {
      final seed = CRDTDocument(documentId: 'seed');
      registry = InMemoryCRDTServerRegistry(documents: {'seed': seed});
      await registry.addDocument('doc');
      final doc = (await registry.getDocument('doc'))!;
      final taken = <String>[];
      registry.snapshots.listen((event) => taken.add(event.documentId));

      seed.takeSnapshot();
      await pumpEventQueue();
      doc.takeSnapshot();
      await pumpEventQueue();
      expect(taken, ['seed', 'doc']);

      await registry.removeDocument('doc');
      doc.takeSnapshot();
      await pumpEventQueue();
      expect(taken, ['seed', 'doc']);
    });

    test('keeps the snapshot a document takes by itself', () async {
      await registry.addDocument('doc');

      final snapshot = (await registry.getDocument('doc'))!.takeSnapshot();
      await pumpEventQueue();

      expect(await registry.getLatestSnapshot('doc'), snapshot);
    });

    group('serves the snapshot a document got by import', () {
      late CRDTDocument source;
      late CRDTFugueTextHandler text;
      late Snapshot imported;

      setUp(() {
        source = CRDTDocument(documentId: 'doc');
        text = CRDTFugueTextHandler(source, 'text')..insert(0, 'a');
        imported = source.takeSnapshot();
      });

      test('before it was handed over', () async {
        registry = InMemoryCRDTServerRegistry(
          documents: {
            'doc': CRDTDocument(documentId: 'doc')..importSnapshot(imported),
          },
        );

        expect((await registry.getLatestSnapshot('doc'))?.id, imported.id);
      });

      test('while it is served, also after one it took', () async {
        await registry.addDocument('doc');
        await registry.createSnapshot('doc');
        final document = (await registry.getDocument('doc'))!
          ..importSnapshot(imported);

        expect(
          (await registry.getLatestSnapshot('doc'))?.id,
          document.snapshot?.id,
        );
      });

      test('unless a newer one was handed over', () async {
        final document = CRDTDocument(documentId: 'doc')
          ..importSnapshot(imported);
        text.insert(1, 'b');
        final newer = source.takeSnapshot();
        registry = InMemoryCRDTServerRegistry(
          documents: {'doc': document},
          snapshots: {'doc': newer},
        );

        expect((await registry.getLatestSnapshot('doc'))?.id, newer.id);
      });
    });

    test('removes documents and their snapshots', () async {
      await registry.addDocument('doc');
      await registry.createSnapshot('doc');
      expect(await registry.getLatestSnapshot('doc'), isA<Snapshot>());

      await registry.removeDocument('doc');

      expect(await registry.hasDocument('doc'), isFalse);
      expect(await registry.getLatestSnapshot('doc'), isNull);
    });

    test('clear empties documents and snapshots', () async {
      await registry.addDocument('a');
      await registry.addDocument('b');
      await registry.createSnapshot('a');

      await registry.clear();

      expect(await registry.documentCount, 0);
      expect(registry.documents, isEmpty);
      expect(registry.snapshotsByDocument, isEmpty);
    });

    test(
      'a change carrying an unknown operation kind is not an out-of-sync one',
      () async {
        await registry.addDocument('doc');
        final document = (await registry.getDocument('doc'))!;
        final text = CRDTFugueTextHandler(document, 'text');

        final author = PeerId.generate();
        final change = Change.fromPayloadBytes(
          id: OperationId(author, HybridLogicalClock(l: 100, c: 1)),
          deps: {},
          author: author,
          payloadBytes: OperationEnvelopeCodec.encode(
            handlerType: text.handlerType,
            handlerId: text.id,
            kind: 99,
            body: Uint8List(0),
          ),
        );

        // Applying is zero-decode, so the change lands. What matters is that it
        // is not reported as a causality gap: the server answers that with a
        // resync, and resyncing cannot teach an old peer a newer operation.
        expect(await registry.applyChange('doc', change), isTrue);

        // The disagreement shows up on the read instead, where the client can
        // turn it into "this peer needs an upgrade".
        expect(
          () => text.value,
          throwsA(isA<UnknownOperationKindException>()),
        );
      },
    );
  });
}
