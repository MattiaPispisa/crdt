// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/snapshot_only_authors.dart';
import 'package:test/test.dart';

void main() {
  group('snapshotOnlyAuthors', () {
    late CRDTDocument document;
    late CRDTFugueTextHandler text;
    final nothing = VersionVector({});

    Set<PeerId> authorsOf(
      CRDTDocument document, {
      required VersionVector serverVersion,
      VersionVector? pruned,
      Iterable<Change> unsent = const [],
    }) =>
        snapshotOnlyAuthors(
          document,
          serverVersion: serverVersion,
          pruned: pruned ?? nothing,
          unsent: unsent,
        );

    setUp(() {
      document = CRDTDocument(peerId: PeerId.generate());
      text = CRDTFugueTextHandler(document, 'content')..insert(0, 'a');
    });

    test('is empty without a snapshot', () {
      expect(authorsOf(document, serverVersion: nothing), isEmpty);
    });

    test('is each author the server and the history lack', () {
      final other = CRDTDocument(peerId: PeerId.generate());
      CRDTFugueTextHandler(other, 'content').insert(0, 'b');
      document
        ..importChanges(other.exportChanges())
        ..takeSnapshot();
      final otherOnly = other.getVersionVector();

      expect(
        authorsOf(document, serverVersion: nothing),
        {document.peerId, other.peerId},
      );
      expect(
        authorsOf(document, serverVersion: otherOnly),
        {document.peerId},
      );
      expect(
        authorsOf(
          document,
          serverVersion: document.getVersionVector(),
        ),
        isEmpty,
      );
    });

    test('leaves out what the history or the unsent changes hold', () {
      final changes = document.exportChanges();
      document.takeSnapshot(pruneHistory: false);
      expect(authorsOf(document, serverVersion: nothing), isEmpty);

      document.takeSnapshot();
      expect(
        authorsOf(
          document,
          serverVersion: nothing,
          unsent: changes,
        ),
        isEmpty,
      );
    });

    test('counts only the change at the clock of the snapshot', () {
      final before = document.exportChanges();
      text.insert(1, 'b');
      document.takeSnapshot();
      text.insert(2, 'c');

      expect(
        authorsOf(
          document,
          serverVersion: nothing,
          unsent: before,
        ),
        {document.peerId},
      );
    });

    test('counts what was pruned and the server lacks', () {
      final pruned = document.getVersionVector();
      document.takeSnapshot();
      text.insert(1, 'b');
      document.takeSnapshot(pruneHistory: false);
      Set<PeerId> authors({required VersionVector server}) => authorsOf(
            document,
            serverVersion: server,
            pruned: pruned,
          );

      expect(authors(server: nothing), contains(document.peerId));
      expect(authors(server: pruned), isEmpty);
    });
  });
}
