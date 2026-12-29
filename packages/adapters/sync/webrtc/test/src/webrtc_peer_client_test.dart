// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:crdt_webrtc_sync/signaling_server.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../helpers/fake_webrtc.dart';

const _room = 'doc';

PeerId _peerId(int n) =>
    PeerId.parse('00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}');

String _textOf(CRDTDocument document) =>
    document.handler(CRDTFugueTextHandler.spec, 'text').value;

void _write(CRDTDocument document, String text) =>
    document.handler(CRDTFugueTextHandler.spec, 'text').insert(0, text);

/// Waits until [client] is linked to [others], and to no other peer.
Future<void> _linkedTo(WebRtcPeerClient client, Set<PeerId> others) {
  final expected = equals(others);
  return waitFor(
    client.peers,
    () => expected.matches(client.peersValue, {}),
  );
}

/// Sends [key] as its secret, and keeps the secrets it gets.
class _KeyAuthenticator implements PeerAuthenticator {
  _KeyAuthenticator(this.key) : received = [];

  final String key;
  final List<Map<String, dynamic>?> received;

  @override
  Map<String, dynamic> credentials(PeerAuthContext context) => {'key': key};

  @override
  bool accept(PeerAuthContext context, Map<String, dynamic>? credentials) {
    received.add(credentials);
    return true;
  }
}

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
        return token != 'wrong';
      },
    );
    expect(await server.start(), isTrue);
    url = 'ws://127.0.0.1:${server.port}';
    rtc = FakeRtc();
  });

  tearDown(() => server.dispose());

  /// A peer whose client [create] makes; both are disposed at the end.
  WebRtcPeerClient peerWith(
    int n,
    WebRtcPeerClient Function(CRDTDocument document) create,
  ) {
    final document = CRDTDocument(documentId: _room, peerId: _peerId(n));
    final client = create(document);
    addTearDown(() {
      client.dispose();
      document.dispose();
    });
    return client;
  }

  WebRtcPeerClient peer(int n, {String? token}) => peerWith(
        n,
        (document) => WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: rtc.create,
          token: token,
        ),
      );

  test('three peers converge with the default configuration', () async {
    final clients = [peer(1), peer(2), peer(3)];
    expect(clients.first.url, url);
    for (final client in clients) {
      expect(await client.connect(), isTrue);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
      _write(client.document, 'p${client.document.peerId} ');
    }

    final ids = {for (final client in clients) client.document.peerId};
    for (final client in clients) {
      await _linkedTo(client, ids.difference({client.document.peerId}));
    }
    final length = ids.fold(0, (length, id) => length + 'p$id '.length);
    for (final client in clients) {
      await waitFor(
        client.document.updates,
        () => _textOf(client.document).length == length,
      );
    }
    expect(
      clients.map((client) => _textOf(client.document)).toSet(),
      hasLength(1),
    );
    expect(
      rtc.configurations,
      everyElement(WebRtcPeerConnector.defaultConfiguration),
    );
    expect(tokens, [null, null, null]);

    for (final client in clients) {
      final closed = client.connectionStatus.drain<void>();
      client.dispose();
      await closed;
    }
    await Future.wait(rtc.created.map((pc) => pc.whenClosed));
    // Two for each of the three links.
    expect(rtc.created.map((pc) => pc.closed), List.filled(6, true));
  });

  test('the token and the configuration reach their side', () async {
    const configuration = <String, dynamic>{'iceServers': <Object>[]};
    final a = peer(1, token: 'secret');
    final b = peerWith(
      2,
      (document) => WebRtcPeerClient(
        url: url,
        document: document,
        createPeerConnection: rtc.create,
        configuration: configuration,
      ),
    );
    await a.connect();
    await b.connect();

    await _linkedTo(a, {_peerId(2)});
    expect(tokens, ['secret', null]);
    // Peer 1 dials, peer 2 accepts: one connection each.
    expect(rtc.configurations, [
      WebRtcPeerConnector.defaultConfiguration,
      configuration,
    ]);
  });

  test('the authenticator reaches each link', () async {
    final authenticators = [_KeyAuthenticator('a'), _KeyAuthenticator('b')];
    final clients = [
      for (final (i, authenticator) in authenticators.indexed)
        peerWith(
          i + 1,
          (document) => WebRtcPeerClient(
            url: url,
            document: document,
            createPeerConnection: rtc.create,
            authenticator: authenticator,
          ),
        ),
    ];
    for (final client in clients) {
      await client.connect();
    }

    await _linkedTo(clients.first, {_peerId(2)});
    expect(authenticators.first.received, [
      {'key': 'b'},
    ]);
    expect(authenticators.last.received, [
      {'key': 'a'},
    ]);
  });

  test('the compressor reaches each link', () async {
    final clients = [
      for (final n in [1, 2])
        peerWith(
          n,
          (document) => WebRtcPeerClient(
            url: url,
            document: document,
            createPeerConnection: rtc.create,
            compressor: const ReversingCompressor(),
          ),
        ),
    ];
    for (final client in clients) {
      await client.connect();
    }

    await _linkedTo(clients.first, {_peerId(2)});
    final hello = rtc.created.first.channels.single.sent.first;
    expect(
      jsonDecode(utf8.decode(const ReversingCompressor().decompress(hello))),
      containsPair('documentId', _room),
    );
  });

  test('the buffer thresholds reach each data channel', () async {
    final a = peerWith(
      1,
      (document) => WebRtcPeerClient(
        url: url,
        document: document,
        createPeerConnection: rtc.create,
        maxBufferedAmount: 100,
        bufferedAmountLowThreshold: 7,
      ),
    );
    final b = peer(2);
    await a.connect();
    await b.connect();
    await _linkedTo(a, {_peerId(2)});
    await _linkedTo(b, {_peerId(1)});
    await pumpEventQueue();

    final channel = rtc.created.first.channels.single;
    expect(channel.bufferedAmountLowThreshold, 7);
    final sent = channel.sent.length;
    channel.bufferedAmount = 99;
    _write(a.document, 'x');
    await pumpEventQueue();
    expect(channel.sent, hasLength(sent));

    channel.drain(7);
    await waitFor(b.document.updates, () => _textOf(b.document) == 'x');
  });

  test('dialTimeout reaches the connector', () async {
    const dialTimeout = Duration(milliseconds: 50);
    rtc.connects = false;
    final a = peerWith(
      1,
      (document) => WebRtcPeerClient(
        url: url,
        document: document,
        createPeerConnection: rtc.create,
        dialTimeout: dialTimeout,
      ),
    );
    final fault = a.faults.first;
    await a.connect();
    await peer(2).connect();

    expect(
      (await fault).error,
      isA<TimeoutException>()
          .having((e) => e.duration, 'duration', dialTimeout)
          .having(
            (e) => e.message,
            'message',
            startsWith('[WebRtcPeerConnector]'),
          ),
    );
  });

  test('the reconnect delays reach the redials', () async {
    rtc.createError = 'no WebRTC';
    final timers = <Duration>[];
    final faults = <SyncFault>[];
    final a = runZoned(
      () => peerWith(
        1,
        (document) => WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: rtc.create,
          reconnectBaseDelay: const Duration(milliseconds: 3),
          reconnectMaxDelay: const Duration(milliseconds: 11),
          reconnectJitter: Duration.zero,
        ),
      )
        ..faults.listen(faults.add)
        ..connect().ignore(),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          timers.add(duration);
          return parent.createTimer(zone, duration, callback);
        },
      ),
    );
    await peer(2).connect();

    // One fault per failed dial.
    await waitFor(a.faults, () => faults.length == 5);
    // The sockets have timers of their own.
    final redials = timers.map((delay) => delay.inMilliseconds).where(
          const {3, 6, 11}.contains,
        );
    expect(redials.take(4), [3, 6, 11, 11]);
  });

  /// Peer 1, made by [create], linked to a peer with the defaults. Peer 1
  /// dials, so its data channel is the first of the first peer connection.
  Future<(WebRtcPeerClient, WebRtcPeerClient)> linked(
    WebRtcPeerClient Function(CRDTDocument document) create,
  ) async {
    final a = peerWith(1, create);
    final b = peer(2);
    await a.connect();
    await b.connect();
    await _linkedTo(a, {_peerId(2)});
    await _linkedTo(b, {_peerId(1)});
    return (a, b);
  }

  test('the hello states the capabilities and maxMessageSize', () async {
    await linked(
      (document) => WebRtcPeerClient(
        url: url,
        document: document,
        createPeerConnection: rtc.create,
        capabilities: DocumentCapabilities({
          'custom': const HandlerFormats(operationKinds: {0}),
        }),
        maxMessageSize: 123456,
      ),
    );

    final hello = utf8.decode(rtc.created.first.channels.single.sent.first);
    expect(hello, contains('"custom"'));
    expect(jsonDecode(hello), containsPair('maxMessageSize', 123456));
  });

  test('maxFrameSize splits what a link sends', () async {
    final (a, b) = await linked(
      (document) => WebRtcPeerClient(
        url: url,
        document: document,
        createPeerConnection: rtc.create,
        maxFrameSize: 2048,
      ),
    );
    final channel = rtc.created.first.channels.single;

    _write(a.document, 'x' * 5000);
    await waitFor(b.document.updates, () => _textOf(b.document).length == 5000);

    final sizes = channel.sent.map((frame) => frame.length);
    expect(sizes, contains(2048));
    expect(sizes, everyElement(lessThanOrEqualTo(2048)));
  });

  test('maxBufferSize bounds what waits for a link', () async {
    final (a, _) = await linked(
      (document) => WebRtcPeerClient(
        url: url,
        document: document,
        createPeerConnection: rtc.create,
        maxBufferSize: 2000,
        maxBufferedAmount: 100,
        bufferedAmountLowThreshold: 7,
      ),
    );
    final fault = a.faults.first;

    // The channel buffers too much: what the link sends now waits.
    rtc.created.first.channels.single.bufferedAmount = 99;
    for (var i = 0; i < 20; i++) {
      _write(a.document, 'x' * 200);
    }

    expect((await fault).error.toString(), contains('max: 2000 bytes'));
  });

  test('the handshake and ping settings reach each link', () async {
    final timers = <Duration>[];
    final periodic = <Duration>[];
    final faults = <SyncFault>[];
    final (a, _) = await runZoned(
      () => linked(
        (document) => WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: rtc.create,
          handshakeTimeout: const Duration(milliseconds: 7001),
          pingInterval: const Duration(milliseconds: 23),
          pingTimeout: const Duration(milliseconds: 301),
        )..faults.listen(faults.add),
      ),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          timers.add(duration);
          return parent.createTimer(zone, duration, callback);
        },
        createPeriodicTimer: (self, parent, zone, duration, callback) {
          periodic.add(duration);
          return parent.createPeriodicTimer(zone, duration, callback);
        },
      ),
    );
    expect(timers, contains(const Duration(milliseconds: 7001)));
    expect(periodic, contains(const Duration(milliseconds: 23)));

    // Peer 2 is heard no more: only a short timeout ends the link in time.
    final silentSince = DateTime.now();
    rtc.accepted.single.remote = null;
    await waitFor(a.faults, () => faults.isNotEmpty);

    expect(faults.first.error, isA<TimeoutException>());
    expect(
      DateTime.now().difference(silentSince),
      lessThan(const Duration(seconds: 10)),
    );
  });

  test('maxFrameSize goes up to the 256 KiB data channel limit', () {
    final document = CRDTDocument(documentId: _room, peerId: _peerId(1));
    addTearDown(document.dispose);
    WebRtcPeerClient client(int maxFrameSize) => WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: rtc.create,
          maxFrameSize: maxFrameSize,
        );

    expect(
      () => client(256 * 1024 + 1),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          startsWith('[WebRtcPeerClient]'),
        ),
      ),
    );
    client(256 * 1024).dispose();
  });

  test('a refused token gives the signaling refusal', () async {
    final a = peer(1, token: 'wrong');

    expect(await a.connect(), isFalse);
    expect(a.signalingRefusal?.code, SignalingProtocol.errorJoinRefused);
  });

  test('plugins reach the peer client', () async {
    final plugins = [
      for (final name in ['a', 'b'])
        ClientAwarenessPlugin(initialMetadata: {'name': name}),
    ];
    for (final (i, plugin) in plugins.indexed) {
      final client = peerWith(
        i + 1,
        (document) => WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: rtc.create,
          plugins: [plugin],
        ),
      );
      expect(await client.connect(), isTrue);
    }

    for (final plugin in plugins) {
      await waitFor(
        plugin.awarenessStream,
        () => plugin.awareness.states.length == 2,
      );
    }
    expect(
      plugins.first.awareness.states['${_peerId(2)}']?.metadata['name'],
      'b',
    );
  });

  test('the signaling ping settings reach the signaling client', () async {
    final signaling = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => signaling.close(force: true));
    final events = StreamController<String>.broadcast();
    addTearDown(events.close);
    final seen = <String>[];
    events.stream.listen(seen.add);
    // Answers the join, then stays silent: no pong.
    signaling.transform(WebSocketTransformer()).listen((socket) {
      events.add('connection');
      socket.listen((data) {
        final json =
            jsonDecode(utf8.decode(data as List<int>)) as Map<String, dynamic>;
        final message =
            SignalingMessage.fromJson(json) ?? Message.fromJson(json);
        if (message is SignalingJoinMessage) {
          const joined = SignalingJoinedMessage(documentId: _room, peers: []);
          socket.add(utf8.encode(jsonEncode(joined.toJson())));
        } else if (message is PingMessage) {
          events.add('ping');
        }
      });
    });
    final client = peerWith(
      1,
      (document) => WebRtcPeerClient(
        url: 'ws://127.0.0.1:${signaling.port}',
        document: document,
        createPeerConnection: rtc.create,
        signalingPingInterval: const Duration(milliseconds: 20),
        signalingPingTimeout: const Duration(milliseconds: 200),
      ),
    );
    expect(await client.connect(), isTrue);

    // The default interval and timeout are longer than this wait.
    await waitFor(
      events.stream,
      () =>
          seen.contains('ping') &&
          seen.where((event) => event == 'connection').length > 1,
    );
  });

  test('a signaling that closes gives one fault with the close code', () async {
    final signaling = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => signaling.close(force: true));
    final sockets = <WebSocket>[];
    signaling.transform(WebSocketTransformer()).listen((socket) {
      sockets.add(socket);
      const joined = SignalingJoinedMessage(documentId: _room, peers: []);
      socket
        ..listen((_) {})
        ..add(utf8.encode(jsonEncode(joined.toJson())));
    });
    url = 'ws://127.0.0.1:${signaling.port}';
    final client = peer(1);
    final faults = <SyncFault>[];
    client.faults.listen(faults.add);
    expect(await client.connect(), isTrue);

    await sockets.single.close(4001, 'kicked');
    await waitFor(
      client.connectionStatus,
      () => sockets.length == 2 && client.connectionStatusValue.isConnected,
    );

    expect(faults.single.kind, SyncFaultKind.connection);
    expect(
      faults.single.error,
      isA<TransportClosedException>()
          .having((e) => e.code, 'code', 4001)
          .having((e) => e.reason, 'reason', 'kicked'),
    );
    expect(faults.single.stackTrace, isNotNull);
  });

  test('a signaling ping timeout must be longer than the interval', () {
    final document = CRDTDocument(documentId: _room, peerId: _peerId(1));
    addTearDown(document.dispose);
    WebRtcPeerClient client({Duration? interval, Duration? timeout}) =>
        WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: rtc.create,
          signalingPingInterval: interval,
          signalingPingTimeout: timeout,
        );
    final throwsPingError = throwsA(
      isA<ArgumentError>().having(
        (e) => e.message,
        'message',
        startsWith('[WebRtcPeerClient]'),
      ),
    );

    // The missing value of each pair is the default: 15 s and 30 s.
    expect(
      () => client(interval: const Duration(seconds: 60)),
      throwsPingError,
    );
    expect(
      () => client(timeout: const Duration(seconds: 15)),
      throwsPingError,
    );
    client(
      interval: const Duration(seconds: 60),
      timeout: const Duration(seconds: 150),
    ).dispose();
  });

  test('dispose leaves the signaling room', () async {
    final a = peer(1);
    await a.connect();
    expect(server.peersIn(_room), {_peerId(1)});

    a.dispose();
    await waitFor(server.serverEvents, () => server.rooms.isEmpty);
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
    await _linkedTo(client, {_peerId(1)});
    await waitFor(
      replica.document.updates,
      () => _textOf(replica.document) == 'hello',
    );

    await replica.close();
    await waitFor(
      server.serverEvents,
      () => server.peersIn(_room).length == 1,
    );
  });
}
