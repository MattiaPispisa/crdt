// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/central/server/document_catalog.dart';
import 'package:persistence_conformance/persistence_conformance.dart';
import 'package:test/test.dart';

void main() {
  group('InMemoryServerDocumentCatalog', () {
    test('starts empty', () async {
      expect(await InMemoryServerDocumentCatalog().documentIds, isEmpty);
    });

    test('starts from the ids it was given', () async {
      final catalog = InMemoryServerDocumentCatalog(documentIds: {'a', 'b'});

      expect(await catalog.documentIds, {'a', 'b'});
    });

    test('adding the same id twice is not an error', () async {
      final catalog = InMemoryServerDocumentCatalog();

      await catalog.add('a');
      await catalog.add('a');

      expect(await catalog.documentIds, {'a'});
    });

    test('removing an id that is not there is not an error', () async {
      final catalog = InMemoryServerDocumentCatalog(documentIds: {'a'});

      await catalog.remove('b');

      expect(await catalog.documentIds, {'a'});
    });

    test('hands back a copy, so a caller cannot move what it holds', () async {
      final catalog = InMemoryServerDocumentCatalog(documentIds: {'a'});

      (await catalog.documentIds).add('b');

      expect(await catalog.documentIds, {'a'});
    });

    test('does not keep the set it was built from', () async {
      final seed = {'a'};
      final catalog = InMemoryServerDocumentCatalog(documentIds: seed);

      seed.add('b');

      expect(await catalog.documentIds, {'a'});
    });
  });

  group('BackendDocumentCatalog', () {
    test('lists a document it added, until it removes it', () async {
      final backend = InMemoryStorageBackend();
      final catalog = BackendDocumentCatalog(backend);

      await catalog.add('a');
      expect(await catalog.documentIds, {'a'});

      await catalog.remove('a');
      expect(await catalog.documentIds, isEmpty);
    });
  });
}
