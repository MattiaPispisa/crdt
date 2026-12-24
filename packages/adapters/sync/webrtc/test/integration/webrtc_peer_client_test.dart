// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('browser')
library;

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:dart_webrtc/dart_webrtc.dart' as webrtc;
import 'package:test/test.dart';

/// No ICE servers, so the test runs offline (see `dart_test.yaml`).
const _offline = <String, dynamic>{'iceServers': <Object>[]};

const _room = 'doc';

PeerId _peerId(int n) =>
    PeerId.parse('00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}');

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

CRDTFugueTextHandler _textOf(CRDTDocument document) =>
    document.handler(CRDTFugueTextHandler.spec, 'text');

void main() {
  late String url;

  setUp(() async {
    final server = spawnHybridUri('../helpers/signaling_server_hybrid.dart');
    url = 'ws://127.0.0.1:${await server.stream.first}';
  });

  test(
    'two clients and a replica converge through the signaling server',
    () async {
      final clients = <WebRtcPeerClient>[];
      final documents = <CRDTDocument>[];
      addTearDown(() {
        for (final client in clients) {
          client.dispose();
        }
        for (final document in documents) {
          document.dispose();
        }
      });

      for (final n in [1, 2]) {
        final document = CRDTDocument(documentId: _room, peerId: _peerId(n));
        final client = WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: webrtc.createPeerConnection,
          configuration: _offline,
        );
        documents.add(document);
        clients.add(client);
        expect(await client.connect(), isTrue);
        _textOf(document).insert(0, 'p$n ');
      }

      final replica = await CRDTReplica.open(
        documentId: _room,
        sync: (document) => WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: webrtc.createPeerConnection,
          configuration: _offline,
        ),
      );
      addTearDown(replica.close);
      _textOf(replica.document).insert(0, 'r ');

      final everyone = [...clients, replica.client!];
      await _waitUntil(
        () => everyone.every((client) => client.peersValue.length == 2),
      );
      const length = 'p1 p2 r '.length;
      await _waitUntil(
        () => everyone.every(
          (client) => _textOf(client.document).value.length == length,
        ),
      );
      expect(
        everyone.map((client) => _textOf(client.document).value).toSet(),
        hasLength(1),
      );
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test(
    'two clients see the presence of each other over a data channel',
    () async {
      final plugins = [
        for (final name in ['a', 'b'])
          ClientAwarenessPlugin(initialMetadata: {'name': name}),
      ];
      for (final (i, plugin) in plugins.indexed) {
        final document =
            CRDTDocument(documentId: _room, peerId: _peerId(i + 1));
        final client = WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: webrtc.createPeerConnection,
          configuration: _offline,
          plugins: [plugin],
        );
        addTearDown(() {
          client.dispose();
          document.dispose();
        });
        expect(await client.connect(), isTrue);
      }

      Object? nameSeen(int by, int of) =>
          plugins[by].awareness.states['${_peerId(of + 1)}']?.metadata['name'];
      await _waitUntil(() => nameSeen(0, 1) == 'b' && nameSeen(1, 0) == 'a');

      plugins.last.updateLocalState({'cursor': 7});
      await _waitUntil(
        () =>
            plugins
                .first.awareness.states['${_peerId(2)}']?.metadata['cursor'] ==
            7,
      );
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
