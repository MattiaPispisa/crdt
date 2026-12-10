// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:crdt_webrtc_sync/signaling_server.dart';
import 'package:test/test.dart';

import '../helpers/fake_webrtc.dart';

const _room = 'doc';

PeerId _peerId(int n) =>
    PeerId.parse('00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}');

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

String _textOf(CRDTDocument document) =>
    document.handler(CRDTFugueTextHandler.spec, 'text').value;

void _write(CRDTDocument document, String text) =>
    document.handler(CRDTFugueTextHandler.spec, 'text').insert(0, text);

void main() {
  late WebSocketSignalingServer server;
  late FakeRtc rtc;
  late String url;
  late List<String?> tokens;

  setUp(() async {
    tokens = [];
    server = WebSocketSignalingServer(
      port: 0,
      address: InternetAddress.loopbackIPv4,
      authorize: (room, peerId, token) {
        tokens.add(token);
        return true;
      },
    );
    expect(await server.start(), isTrue);
    url = 'ws://127.0.0.1:${server.port}';
    rtc = FakeRtc();
  });

  tearDown(() => server.dispose());

  WebRtcPeerClient peer(
    int n, {
    String? token,
    Map<String, dynamic>? configuration,
  }) {
    final document = CRDTDocument(documentId: _room, peerId: _peerId(n));
    final client = configuration == null
        ? WebRtcPeerClient(
            url: url,
            document: document,
            createPeerConnection: rtc.create,
            token: token,
          )
        : WebRtcPeerClient(
            url: url,
            document: document,
            createPeerConnection: rtc.create,
            configuration: configuration,
          );
    addTearDown(() {
      client.dispose();
      document.dispose();
    });
    return client;
  }

  test('three peers converge with the default configuration', () async {
    final clients = [peer(1), peer(2), peer(3)];
    expect(clients.first.url, url);
    for (final client in clients) {
      expect(await client.connect(), isTrue);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
      _write(client.document, 'p${client.document.peerId} ');
    }

    await _waitUntil(
      () => clients.every((client) => client.peersValue.length == 2),
    );
    await _waitUntil(
      () =>
          clients.map((c) => _textOf(c.document)).toSet().length == 1 &&
          _textOf(clients.first.document).length ==
              clients.fold(0, (n, c) => n + 'p${c.document.peerId} '.length),
    );
    expect(
      rtc.configurations,
      everyElement(WebRtcPeerConnector.defaultConfiguration),
    );
    expect(tokens, [null, null, null]);
  });

  test('the token and the configuration reach their side', () async {
    const configuration = <String, dynamic>{'iceServers': <Object>[]};
    final a = peer(1, token: 'secret');
    final b = peer(2, configuration: configuration);
    await a.connect();
    await b.connect();

    await _waitUntil(() => a.peersValue.isNotEmpty);
    expect(tokens, ['secret', null]);
    // Peer 1 dials, peer 2 accepts: one connection each.
    expect(rtc.configurations, [
      WebRtcPeerConnector.defaultConfiguration,
      configuration,
    ]);
  });

  test('maxFrameSize stays under the 256 KiB data channel limit', () {
    final document = CRDTDocument(documentId: _room, peerId: _peerId(1));
    addTearDown(document.dispose);
    WebRtcPeerClient client(int maxFrameSize) => WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: rtc.create,
          maxFrameSize: maxFrameSize,
        );

    expect(
      () => client(255 * 1024 + 1),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          startsWith('[WebRtcPeerClient]'),
        ),
      ),
    );
    client(255 * 1024).dispose();
  });

  test('dispose leaves the signaling room', () async {
    final a = peer(1);
    await a.connect();
    expect(server.peersIn(_room), {_peerId(1)});

    a.dispose();
    await _waitUntil(() => server.rooms.isEmpty);
  });

  test('a replica infers the client type and syncs through it', () async {
    final other = peer(1);
    await other.connect();
    _write(other.document, 'hello');

    final replica = await CRDTReplica.open(
      documentId: _room,
      sync: (document) => WebRtcPeerClient(
        url: url,
        document: document,
        createPeerConnection: rtc.create,
      ),
    );
    addTearDown(replica.close);

    // `peersValue` and `url` exist on WebRtcPeerClient only.
    final client = replica.client!;
    expect(client.url, url);
    await _waitUntil(() => client.peersValue.contains(_peerId(1)));
    await _waitUntil(() => _textOf(replica.document) == 'hello');

    await replica.close();
    await _waitUntil(() => server.peersIn(_room).length == 1);
  });
}
