// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync_serverpod_example/src/host.dart';
import 'package:test/test.dart';

void main() {
  group('ExampleHost', () {
    late Directory dbDir;

    setUp(() async {
      dbDir = await Directory.systemTemp.createTemp('serverpod_example_');
    });

    tearDown(() => dbDir.delete(recursive: true));

    test(
      'open() creates the example document, leaving the host to start',
      () async {
        final example = await ExampleHost.open(dbPath: dbDir.path);
        addTearDown(example.dispose);

        expect(example.host.isRunning, isFalse);
        expect(
          await example.host.serverRegistry.hasDocument(exampleDocumentId),
          isTrue,
        );
      },
    );

    test('an edit to the document survives a restart', () async {
      final first = await ExampleHost.open(dbPath: dbDir.path);
      try {
        final document = await first.host.serverRegistry.getDocument(
          exampleDocumentId,
        );
        CRDTFugueTextHandler(document!, 'body').insert(0, 'Hello');
      } finally {
        await first.dispose();
      }

      final second = await ExampleHost.open(dbPath: dbDir.path);
      addTearDown(second.dispose);

      final document = await second.host.serverRegistry.getDocument(
        exampleDocumentId,
      );
      expect(CRDTFugueTextHandler(document!, 'body').value, 'Hello');
    });
  });
}
