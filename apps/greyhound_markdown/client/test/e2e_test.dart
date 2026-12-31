// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

// End-to-end test against a real relay server on ws://localhost:8787: one of
// ../server, ../server_dart_frog, ../server_serverpod. Run explicitly with:
//   flutter test --dart-define=E2E=true test/e2e_test.dart
import 'dart:async';

import 'dart:math';
import 'dart:ui';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_socket_sync/replica.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/greyhound_core.dart';
import 'package:greyhound_markdown_client/config.dart';

const _e2e = bool.fromEnvironment('E2E');

const _limit = Duration(seconds: 10);

/// Returns once [done] is true, checked now and at each of [events].
Future<void> _until(Stream<Object?> events, bool Function() done) async {
  if (done()) {
    return;
  }
  await events.firstWhere((_) => done()).timeout(_limit);
}

({
  CRDTDocument doc,
  CRDTFugueTextHandler text,
  CRDTSyncClient sync,
  AwarenessService awareness,
})
_makeClient(String roomId, String name) {
  // The document id IS the relay room key.
  final doc = CRDTDocument(documentId: roomId);
  final text = CRDTFugueTextHandler(doc, kHandlerId);
  final awareness = AwarenessService(
    name: name,
    color: const Color(0xFF3949AB),
  );
  final sync = greyhoundConfig.createClient(doc, [awareness.plugin]);
  return (doc: doc, text: text, sync: sync, awareness: awareness);
}

void main() {
  test(
    'two clients converge through the real relay server',
    skip: _e2e ? false : 'requires a local relay server (run with -DE2E=true)',
    () async {
      final roomId = 'e2e${Random().nextInt(1 << 30)}';
      final a = _makeClient(roomId, 'Ann');
      final b = _makeClient(roomId, 'Bob');
      addTearDown(() {
        a.sync.dispose();
        b.sync.dispose();
        a.awareness.dispose();
        b.awareness.dispose();
      });

      expect(await a.sync.connect().timeout(_limit), isTrue);
      expect(await b.sync.connect().timeout(_limit), isTrue);

      a.text.insert(0, 'hello');
      // A's edit reaches B.
      await _until(b.doc.updates, () => b.text.value == 'hello');

      b.text.insert(5, ' world');
      await _until(a.doc.updates, () => a.text.value == 'hello world');
      expect(b.text.value, 'hello world');

      // Awareness: A publishes a cursor, B sees it.
      final cursorSeen = Completer<void>();
      b.awareness.peers.addListener(() {
        final seen = b.awareness.peers.value.values.any(
          (p) => p.name == 'Ann' && p.cursor != null,
        );
        if (seen && !cursorSeen.isCompleted) {
          cursorSeen.complete();
        }
      });
      a.awareness.setLocalCursor(a.text.stablePositionAt(3), null);
      await cursorSeen.future.timeout(_limit);

      // A late joiner catches up from the persisted log/snapshot.
      final c = _makeClient(roomId, 'Cy');
      addTearDown(() {
        c.sync.dispose();
        c.awareness.dispose();
      });
      final caughtUp = _until(
        c.doc.updates,
        () => c.text.value == 'hello world',
      );
      expect(await c.sync.connect().timeout(_limit), isTrue);
      await caughtUp;
    },
  );
}
