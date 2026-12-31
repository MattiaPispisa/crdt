// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('browser')
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:dart_webrtc/dart_webrtc.dart' as webrtc;
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../helpers/fake_signaling.dart';
import '../helpers/print_faults.dart';

/// No ICE servers, so the test runs offline (see `dart_test.yaml`).
const _offline = <String, dynamic>{'iceServers': <Object>[]};

const _room = 'doc';

PeerId _peerId(int n) =>
    PeerId.parse('00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}');

CRDTFugueTextHandler _textOf(CRDTDocument document) =>
    document.handler(CRDTFugueTextHandler.spec, 'text');

void main() {
  late FakeSignalingHub hub;
  late List<webrtc.RTCPeerConnection> created;

  Future<webrtc.RTCPeerConnection> create(
    Map<String, dynamic> configuration,
  ) async {
    final connection = await webrtc.createPeerConnection(configuration);
    created.add(connection);
    return connection;
  }

  Future<WebRtcPeerConnector> connector(PeerId id) async {
    final signaling = FakeSignalingChannel(hub);
    await signaling.join(room: _room, peerId: id);
    final connector = WebRtcPeerConnector(
      signaling: signaling,
      createPeerConnection: create,
      configuration: _offline,
    );
    printFaultsOnFailure('$id', connector.faults);
    addTearDown(() async {
      await connector.close();
      await signaling.close();
    });
    return connector;
  }

  setUp(() {
    hub = FakeSignalingHub();
    created = [];
  });

  test('createPeerConnection of dart_webrtc fits the parameter', () {
    const CreatePeerConnection fits = webrtc.createPeerConnection;
    expect(fits, isNotNull);
  });

  runTransportConnectionConformanceTests(
    name: 'DataChannelConnection over Chrome',
    earlyCloseLosesMessages: true,
    connect: () async {
      final dialer = await connector(_peerId(1));
      final acceptor = await connector(_peerId(2));
      final accepted = acceptor.incoming.first;
      final dialed = await dialer.dial(_peerId(2));
      return (dialed, (await accepted).connection);
    },
  );

  group('two connectors', () {
    late WebRtcPeerConnector a;
    late WebRtcPeerConnector b;
    late Stream<IncomingPeerConnection> incomingOfB;
    late List<IncomingPeerConnection> acceptedByB;

    /// Dials B from A; returns both ends.
    Future<(TransportConnection, IncomingPeerConnection)> link() async {
      final atA = await a.dial(_peerId(2));
      await waitFor(incomingOfB, () => acceptedByB.isNotEmpty);
      return (atA, acceptedByB.single);
    }

    setUp(() async {
      a = await connector(_peerId(1));
      b = await connector(_peerId(2));
      acceptedByB = [];
      // Listening starts the connector: it hears offers from then on.
      incomingOfB = b.incoming.asBroadcastStream()..listen(acceptedByB.add);
    });

    test('open a channel offline, with small signaling payloads', () async {
      final (atA, atB) = await link();
      expect(atB.peerId, _peerId(1));

      final toB = atB.connection.incoming.first;
      await atA.send([1, 2, 3]);
      expect(await toB, [1, 2, 3]);
      final toA = atA.incoming.first;
      await atB.connection.send([4]);
      expect(await toA, [4]);

      final largest = hub.sent
          .map((signal) => signal.payload.length)
          .reduce((a, b) => a > b ? a : b);
      expect(largest, lessThan(SignalingProtocol.defaultMaxPayloadSize));
      printOnFailure('largest signaling payload: $largest chars');
    });

    test(
      '20 MiB in 64 KiB frames: backpressure keeps the send queue open',
      () async {
        // Without waiting, `send` throws past the 16 MiB send queue.
        const frame = 64 * 1024;
        const frames = 320;
        final (atA, atB) = await link();
        var received = 0;
        var inOrder = true;
        final incoming = atB.connection.incoming.asBroadcastStream();
        final subscription = incoming.listen((data) {
          inOrder &= data.length == frame && data[0] == received % 256;
          received++;
        });

        for (var i = 0; i < frames; i++) {
          await atA.send(Uint8List(frame)..[0] = i % 256);
        }
        await waitFor(incoming, () => received == frames);
        expect(inOrder, isTrue);
        await subscription.cancel();
      },
      timeout: const Timeout(Duration(minutes: 1)),
    );

    test('closing delivers the messages still buffered first', () async {
      const count = 16;
      const size = 64 * 1024;
      final (atA, atB) = await link();
      final received = atB.connection.incoming.toList();

      for (var i = 0; i < count; i++) {
        await atA.send(Uint8List(size)..[0] = i);
      }
      await atA.close();

      expect(
        [
          for (final message in await received.timeout(
            const Duration(seconds: 15),
          ))
            (message.length, message[0]),
        ],
        [for (var i = 0; i < count; i++) (size, i)],
      );
    });

    test('a large state goes in frames of exactly 256 KiB', () async {
      const maxFrameSize = 256 * 1024;
      final (atA, atB) = await link();
      final sentByA = _CountingConnection(atA);
      final documentA = CRDTDocument(documentId: _room, peerId: _peerId(1));
      final documentB = CRDTDocument(documentId: _room, peerId: _peerId(2));
      final linkA = PeerLink(
        connection: sentByA,
        document: documentA,
        maxFrameSize: maxFrameSize,
      );
      final linkB = PeerLink(connection: atB.connection, document: documentB);
      addTearDown(() async {
        await linkA.close();
        await linkB.close();
        documentA.dispose();
        documentB.dispose();
      });

      final large = 'abcdefghij' * (300 * 1024 ~/ 10);
      _textOf(documentA).insert(0, large);
      expect(await Future.wait([linkA.open(), linkB.open()]), [true, true]);

      await waitFor(
        documentB.updates,
        () => _textOf(documentB).value == large,
      );
      expect(sentByA.sizes, contains(maxFrameSize));
      expect(linkA.state, PeerLinkState.open);
      expect(linkA.lastFault, isNull);
      expect(linkB.lastFault, isNull);
    });

    test('closing one side ends both, then frees both peer connections',
        () async {
      final (atA, atB) = await link();
      final endedAtB = atB.connection.incoming.toList();

      await atA.close();
      await endedAtB.timeout(const Duration(seconds: 5));
      expect(atA.isConnected, isFalse);
      expect(atB.connection.isConnected, isFalse);

      expect(created, hasLength(2));
      await _allClosed(created);
    });
  });

  test(
    'three TransportPeerClients converge, also on a large state',
    () async {
      final documents = <CRDTDocument>[];
      final clients = <TransportPeerClient>[];
      addTearDown(() async {
        for (final client in clients) {
          client.dispose();
        }
        await _allClosed(created);
        for (final document in documents) {
          document.dispose();
        }
      });

      Future<CRDTDocument> join(int n) async {
        final document = CRDTDocument(documentId: _room, peerId: _peerId(n));
        final signaling = FakeSignalingChannel(hub);
        final client = TransportPeerClient(
          document: document,
          signaling: signaling,
          connector: WebRtcPeerConnector(
            signaling: signaling,
            createPeerConnection: create,
            configuration: _offline,
          ),
        );
        printFaultsOnFailure('${_peerId(n)}', client.faults);
        documents.add(document);
        clients.add(client);
        expect(await client.connect(), isTrue);
        return document;
      }

      // Over `maxFrameSize` and the 256 KiB WebRTC message limit.
      final large = 'abcdefghij' * (300 * 1024 ~/ 10);
      final first = await join(1);
      _textOf(first).insert(0, large);
      await join(2);
      await join(3);
      _textOf(documents[1]).insert(0, 'two ');
      _textOf(documents[2]).insert(0, 'three ');

      for (final client in clients) {
        await waitFor(client.peers, () => client.peersValue.length == 2);
      }
      final expected = large.length + 'two '.length + 'three '.length;
      for (final document in documents) {
        await waitFor(
          document.updates,
          () => _textOf(document).value.length == expected,
        );
      }
      expect(documents.map((d) => _textOf(d).value).toSet(), hasLength(1));
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}

/// Records the size of each frame sent.
class _CountingConnection implements TransportConnection {
  _CountingConnection(this._inner) : sizes = [];

  final TransportConnection _inner;
  final List<int> sizes;

  @override
  Stream<List<int>> get incoming => _inner.incoming;

  @override
  bool get isConnected => _inner.isConnected;

  @override
  Future<void> send(List<int> data) {
    sizes.add(data.length);
    return _inner.send(data);
  }

  @override
  Future<void> close() => _inner.close();
}

/// Waits until every peer connection of [connections] is closed; the
/// live state, since the cached `connectionState` stays `connected`.
Future<void> _allClosed(List<webrtc.RTCPeerConnection> connections) async {
  var open = connections;
  // Closing a peer connection gives no event.
  final checks = Stream<void>.periodic(const Duration(milliseconds: 10))
      .asyncMap((_) async {
    open = [
      for (final connection in open)
        if (await connection.getConnectionState() !=
            webrtc.RTCPeerConnectionState.RTCPeerConnectionStateClosed)
          connection,
    ];
  });
  await waitFor(checks, () => open.isEmpty);
}
