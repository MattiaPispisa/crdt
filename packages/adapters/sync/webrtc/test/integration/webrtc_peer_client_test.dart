// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('browser')
library;

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:dart_webrtc/dart_webrtc.dart' as webrtc;
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../helpers/print_faults.dart';

/// No ICE servers, so the test runs offline (see `dart_test.yaml`).
const _offline = <String, dynamic>{'iceServers': <Object>[]};

const _room = 'doc';

PeerId _peerId(int n) =>
    PeerId.parse('00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}');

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
        printFaultsOnFailure('${_peerId(n)}', client.faults);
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
      printFaultsOnFailure('replica', replica.client!.faults);
      addTearDown(replica.close);
      _textOf(replica.document).insert(0, 'r ');

      final everyone = [...clients, replica.client!];
      for (final client in everyone) {
        await waitFor(client.peers, () => client.peersValue.length == 2);
      }
      const length = 'p1 p2 r '.length;
      for (final client in everyone) {
        await waitFor(
          client.document.updates,
          () => _textOf(client.document).value.length == length,
        );
      }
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
        printFaultsOnFailure('${_peerId(i + 1)}', client.faults);
        addTearDown(() {
          client.dispose();
          document.dispose();
        });
        expect(await client.connect(), isTrue);
      }

      Future<void> sees(int by, int of, String key, Object value) => waitFor(
            plugins[by].awarenessStream,
            () =>
                plugins[by]
                    .awareness
                    .states['${_peerId(of + 1)}']
                    ?.metadata[key] ==
                value,
          );
      await sees(0, 1, 'name', 'b');
      await sees(1, 0, 'name', 'a');

      plugins.last.updateLocalState({'cursor': 7});
      await sees(0, 1, 'cursor', 7);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
