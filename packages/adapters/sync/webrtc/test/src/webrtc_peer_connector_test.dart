// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:test/test.dart';
import 'package:webrtc_interface/webrtc_interface.dart'
    show RTCDataChannelState, RTCPeerConnectionState;

import '../helpers/fake_signaling.dart';
import '../helpers/fake_webrtc.dart';

PeerId _peerId(int n) =>
    PeerId.parse('00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}');

const _candidateOfUnknownSession = '{"session": "s", "type": "candidate", '
    '"candidate": "c", "sdpMid": "0", "sdpMLineIndex": 0}';

final _a = _peerId(1);
final _b = _peerId(2);

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Condition not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

/// A peer: its signaling channel, joined, and its connector.
class _Node {
  _Node(this.id, this.signaling, this.connector)
      : accepted = [],
        _incoming = null;

  final PeerId id;
  final FakeSignalingChannel signaling;
  final WebRtcPeerConnector connector;
  final List<IncomingPeerConnection> accepted;
  StreamSubscription<IncomingPeerConnection>? _incoming;

  void listen() => _incoming = connector.incoming.listen(accepted.add);

  Future<void> close() async {
    await connector.close();
    await _incoming?.cancel();
    await signaling.close();
  }
}

void main() {
  late FakeSignalingHub hub;
  late FakeRtc rtc;
  final nodes = <_Node>[];

  setUp(() {
    hub = FakeSignalingHub();
    rtc = FakeRtc();
  });

  tearDown(() async {
    await Future.wait(nodes.map((node) => node.close()));
    nodes.clear();
  });

  Future<_Node> node(
    PeerId id, {
    Map<String, dynamic>? configuration,
    Duration connectTimeout = const Duration(seconds: 5),
    bool listen = true,
  }) async {
    final signaling = FakeSignalingChannel(hub);
    await signaling.join(room: 'doc', peerId: id);
    final connector = configuration == null
        ? WebRtcPeerConnector(
            signaling: signaling,
            createPeerConnection: rtc.create,
            connectTimeout: connectTimeout,
            closeTimeout: const Duration(milliseconds: 100),
          )
        : WebRtcPeerConnector(
            signaling: signaling,
            createPeerConnection: rtc.create,
            configuration: configuration,
            connectTimeout: connectTimeout,
            closeTimeout: const Duration(milliseconds: 100),
          );
    final created = _Node(id, signaling, connector);
    if (listen) {
      created.listen();
    }
    nodes.add(created);
    return created;
  }

  List<String> typesFrom(PeerId from) => [
        for (final signal in hub.sent)
          if (signal.from == from) signalOf(signal.payload)['type'] as String,
      ];

  group('dial', () {
    test('opens a data channel the other peer receives', () async {
      final a = await node(_a);
      final b = await node(_b);

      final connection = await a.connector.dial(_b);
      await _waitUntil(() => b.accepted.isNotEmpty);
      final incoming = b.accepted.single;
      expect(incoming.peerId, _a);
      expect(connection.isConnected, isTrue);

      final atB = incoming.connection.incoming.first;
      await connection.send([1, 2, 3]);
      expect(await atB, [1, 2, 3]);
      final atA = connection.incoming.first;
      await incoming.connection.send([4]);
      expect(await atA, [4]);

      expect(rtc.configurations, [
        WebRtcPeerConnector.defaultConfiguration,
        WebRtcPeerConnector.defaultConfiguration,
      ]);
      final init = rtc.created.first.channelInits.single;
      expect(init.ordered, isTrue);
      expect(init.binaryType, 'binary');
      expect(rtc.created.first.channels.single.label, startsWith('crdt_lf'));
    });

    test('passes the RTC configuration as it is', () async {
      const offline = {'iceServers': <Object>[]};
      final a = await node(_a, configuration: offline);
      await node(_b, configuration: offline);

      await a.connector.dial(_b);
      expect(rtc.configurations, [offline, offline]);
    });

    test('sends the offer, then its candidates; queues remote candidates',
        () async {
      rtc.syncCandidates = true;
      final a = await node(_a);
      final b = await node(_b);

      await a.connector.dial(_b);
      await _waitUntil(() => b.accepted.isNotEmpty);

      expect(typesFrom(_a), ['offer', 'candidate', 'candidate']);
      expect(typesFrom(_b), ['answer', 'candidate', 'candidate']);
      // Candidates that arrive before the remote description wait for it.
      expect(rtc.created[0].addedCandidates, hasLength(2));
      expect(rtc.created[1].addedCandidates, hasLength(2));
      final sessions = {
        for (final signal in hub.sent) signalOf(signal.payload)['session'],
      };
      expect(sessions, hasLength(1));
    });

    test('times out, closes the peer connection and tells the other side',
        () async {
      rtc.connects = false;
      final a =
          await node(_a, connectTimeout: const Duration(milliseconds: 100));
      await node(_b);

      await expectLater(a.connector.dial(_b), throwsA(isA<TimeoutException>()));
      await _waitUntil(() => rtc.created.length == 2);
      await _waitUntil(() => rtc.created.every((pc) => pc.closed));
      expect(typesFrom(_a), contains('bye'));
      expect(rtc.created.first.disposeCalls, 1);
    });

    test('fails when the peer connection cannot be created', () async {
      rtc.createError = StateError('no WebRTC');
      final a = await node(_a);

      await expectLater(a.connector.dial(_b), throwsStateError);
      expect(hub.sent, isEmpty);
    });

    test('fails at once when the other side cannot read the offer', () async {
      final a = await node(_a);
      await node(_b);
      rtc.remoteDescriptionError = StateError('bad sdp');

      await expectLater(
        a.connector.dial(_b),
        throwsA(
          isA<StateError>()
              .having((e) => e.message, 'message', contains('dropped')),
        ),
      );
      expect(typesFrom(_b), ['bye']);
      await _waitUntil(() => rtc.created.every((pc) => pc.closed));
    });

    test('fails when the dialer cannot read the answer', () async {
      final a = await node(_a);
      await node(_b);
      final dial = a.connector.dial(_b);
      rtc.answerError = StateError('bad answer');

      await expectLater(dial, throwsStateError);
      expect(typesFrom(_a), contains('bye'));
    });

    test('fails when the signaling channel cannot send', () async {
      final a = await node(_a);
      await a.signaling.leave();

      await expectLater(a.connector.dial(_b), throwsStateError);
      await _waitUntil(() => rtc.created.single.closed);
    });

    test('fails when the peer connection fails before it opens', () async {
      final a = await node(_a);
      rtc.connects = false;
      await node(_b);
      final dial = a.connector.dial(_b);
      await _waitUntil(() => rtc.created.isNotEmpty);
      rtc.created.first.setConnectionState(
        RTCPeerConnectionState.RTCPeerConnectionStateFailed,
      );

      await expectLater(
        dial,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('RTCPeerConnectionStateFailed'),
          ),
        ),
      );
    });

    test('fails when the channel closes before it opens', () async {
      final a = await node(_a);
      rtc.connects = false;
      await node(_b);
      final dial = a.connector.dial(_b);
      await _waitUntil(() => rtc.created.isNotEmpty);
      await _waitUntil(() => rtc.created.first.channels.isNotEmpty);
      rtc.created.first.channels.single
          .setState(RTCDataChannelState.RTCDataChannelClosed);

      await expectLater(dial, throwsStateError);
      await _waitUntil(() => rtc.created.first.closed);
    });
  });

  group('close', () {
    test('closes the channel, waits for it, then the peer connections',
        () async {
      final a = await node(_a);
      final b = await node(_b);
      final connection = await a.connector.dial(_b);
      await _waitUntil(() => b.accepted.isNotEmpty);
      final remoteEnded = b.accepted.single.connection.incoming.toList();

      await connection.close();
      await remoteEnded;
      await _waitUntil(() => rtc.log.length == 5);

      expect(rtc.log.first, startsWith('close channel'));
      // Both channels close before either peer connection.
      expect(rtc.log.sublist(1, 3), everyElement(endsWith('closed')));
      expect(rtc.log.sublist(3), unorderedEquals(['close pc 0', 'close pc 1']));
      expect(rtc.created.map((pc) => pc.disposeCalls), [1, 1]);
    });

    test('a failed peer connection ends its connection', () async {
      final a = await node(_a);
      final b = await node(_b);
      final connection = await a.connector.dial(_b);
      await _waitUntil(() => b.accepted.isNotEmpty);
      final ended = connection.incoming.toList();

      rtc.created.first.setConnectionState(
        RTCPeerConnectionState.RTCPeerConnectionStateFailed,
      );
      await ended;
      expect(connection.isConnected, isFalse);
      await _waitUntil(() => rtc.created.every((pc) => pc.closed));
    });

    test('a channel that never reports closed still frees the peer connection',
        () async {
      final a = await node(_a);
      final b = await node(_b);
      final connection = await a.connector.dial(_b);
      await _waitUntil(() => b.accepted.isNotEmpty);
      rtc.created.first.channels.single.closesSilently = true;

      await connection.close();
      await _waitUntil(() => rtc.created.first.closed);
    });

    test('closing the connector fails a pending dial and closes the open ones',
        () async {
      final a = await node(_a);
      final b = await node(_b);
      final open = await a.connector.dial(_b);
      await _waitUntil(() => b.accepted.isNotEmpty);
      rtc.connects = false;
      final pending = a.connector.dial(_b);
      await _waitUntil(() => rtc.created.length == 4);

      await a.connector.close();
      await expectLater(pending, throwsStateError);
      expect(open.isConnected, isFalse);
      expect(rtc.created.every((pc) => pc.closed), isTrue);
      await expectLater(a.connector.dial(_b), throwsStateError);
      // `close` again is a no-op.
      await a.connector.close();
    });

    test('a peer connection created after close is closed at once', () async {
      final a = await node(_a);
      final dial = a.connector.dial(_b);
      // Before `createPeerConnection` completes.
      await a.connector.close();

      await expectLater(dial, throwsStateError);
      await _waitUntil(() => rtc.created.isNotEmpty);
      await _waitUntil(() => rtc.created.single.closed);
      expect(rtc.created.single.channels, isEmpty);
      expect(hub.sent, isEmpty);
    });

    test('a connector closed before anyone listened still closes', () async {
      final a = await node(_a, listen: false);
      await a.connector.close();
      await expectLater(a.connector.dial(_b), throwsStateError);
    });

    test('a peer connection created while its session closes closes once',
        () async {
      // `createPeerConnection` may end in any microtask of the close.
      for (var delay = 0; delay < 10; delay++) {
        final created = Completer<void>();
        rtc.createGate = created.future;
        final a = await node(_a);
        a.connector.dial(_b).ignore();
        await _settle();

        final closing = a.connector.close();
        for (var i = 0; i < delay; i++) {
          await Future<void>.value();
        }
        created.complete();
        await closing;
      }
      await _waitUntil(() => rtc.created.length == 10);
      await _settle();
      expect(rtc.created.map((pc) => pc.disposeCalls), everyElement(1));
    });

    test('a data channel created after close is closed at once', () async {
      final channelCreated = Completer<void>();
      rtc.channelGate = channelCreated.future;
      final a = await node(_a);
      final dial = a.connector.dial(_b);
      await _waitUntil(
        () =>
            rtc.created.isNotEmpty &&
            rtc.created.single.channelInits.isNotEmpty,
      );

      await a.connector.close();
      await expectLater(dial, throwsStateError);
      channelCreated.complete();
      await _waitUntil(() => rtc.created.single.channels.isNotEmpty);
      await _waitUntil(
        () => rtc.created.single.channels.single.closeCalls == 1,
      );
      expect(hub.sent, isEmpty);
    });
  });

  group('signals', () {
    test('of unknown sessions, unreadable ones and repeated offers are ignored',
        () async {
      final a = await node(_a);
      final b = await node(_b);
      for (final payload in [
        'not json',
        '[]',
        '{"type": "offer", "sdp": "x"}',
        '{"session": "s", "type": "offer"}',
        '{"session": "s", "type": "candidate", "candidate": 1}',
        '{"session": "s", "type": "unknown"}',
        '{"session": "s", "type": "answer", "sdp": "x"}',
        _candidateOfUnknownSession,
        '{"session": "s", "type": "bye"}',
      ]) {
        b.signaling.inject(_a, payload);
      }
      await _settle();
      expect(rtc.created, isEmpty);

      await a.connector.dial(_b);
      await _waitUntil(() => b.accepted.isNotEmpty);
      final offer =
          hub.sent.firstWhere((s) => signalOf(s.payload)['type'] == 'offer');
      b.signaling.inject(_a, offer.payload);
      // The answer for the dialer's session again.
      final answer =
          hub.sent.firstWhere((s) => signalOf(s.payload)['type'] == 'answer');
      a.signaling.inject(_b, answer.payload);
      await _settle();

      expect(rtc.created, hasLength(2));
      expect(b.accepted, hasLength(1));
    });

    test('an offer while dialing the same peer opens a second connection',
        () async {
      final a = await node(_a);
      final b = await node(_b);

      final both = await Future.wait([
        a.connector.dial(_b),
        b.connector.dial(_a),
      ]);
      await _waitUntil(() => a.accepted.isNotEmpty && b.accepted.isNotEmpty);

      expect(both.every((c) => c.isConnected), isTrue);
      expect(a.accepted.single.peerId, _b);
      expect(b.accepted.single.peerId, _a);
      expect(rtc.created, hasLength(4));
    });

    test('a newer offer from a peer replaces its pending one', () async {
      rtc.connects = false;
      final a = await node(_a);
      final b = await node(_b);
      final first = a.connector.dial(_b);
      await _waitUntil(() => typesFrom(_b).contains('answer'));
      a.connector.dial(_b).ignore();

      await expectLater(
        first,
        throwsA(
          isA<StateError>()
              .having((e) => e.message, 'message', contains('dropped')),
        ),
      );
      // The peer connections of the first offer close; the second waits.
      await _waitUntil(() => rtc.created[0].closed && rtc.created[1].closed);
      await _waitUntil(() => rtc.created.length == 4);
      expect(rtc.created.map((pc) => pc.closed), [true, true, false, false]);
      expect(b.accepted, isEmpty);
    });

    test('a second data channel on an accepted session is closed', () async {
      rtc.extraChannel = true;
      final a = await node(_a);
      final b = await node(_b);

      await a.connector.dial(_b);
      await _waitUntil(() => b.accepted.isNotEmpty);
      await _waitUntil(() => rtc.accepted.last.closeCalls == 1);
      expect(rtc.accepted.first.closeCalls, 0);
    });

    test('offers that arrive after close are ignored', () async {
      final a = await node(_a);
      final b = await node(_b, listen: false);
      await b.connector.close();
      rtc.connects = false;

      unawaited(a.connector.dial(_b).then((_) {}, onError: (_) {}));
      await _waitUntil(() => typesFrom(_a).contains('offer'));
      await _settle();
      expect(rtc.created, hasLength(1));
    });

    test('platform callbacks run in the zone of the connector', () async {
      final signaling = FakeSignalingChannel(hub);
      await signaling.join(room: 'doc', peerId: _a);
      final connector = runZoned(
        () => WebRtcPeerConnector(
          signaling: signaling,
          createPeerConnection: rtc.create,
        ),
        zoneValues: {zoneProbe: 'connector'},
      );
      rtc.connects = false;
      await node(_b);

      final dial = connector.dial(_b);
      await _waitUntil(() => rtc.created.isNotEmpty);
      // Fired from the root zone, like `dart_webrtc`; the bye goes from it.
      rtc.created.first.setConnectionState(
        RTCPeerConnectionState.RTCPeerConnectionStateFailed,
      );
      await expectLater(dial, throwsStateError);

      final bye = hub.sent.singleWhere(
        (signal) => signalOf(signal.payload)['type'] == 'bye',
      );
      expect(bye.zone, 'connector');
      await connector.close();
      await signaling.close();
    });
  });

  test('three TransportPeerClients converge over the connector', () async {
    final clients = <TransportPeerClient>[];
    final documents = <CRDTDocument>[];
    for (final n in [1, 2, 3]) {
      final document = CRDTDocument(documentId: 'doc', peerId: _peerId(n));
      final signaling = FakeSignalingChannel(hub);
      final client = TransportPeerClient(
        document: document,
        signaling: signaling,
        connector: WebRtcPeerConnector(
          signaling: signaling,
          createPeerConnection: rtc.create,
        ),
      );
      documents.add(document);
      clients.add(client);
      await client.connect();
      document.handler(CRDTFugueTextHandler.spec, 'text').insert(0, 'p$n ');
    }
    String textOf(CRDTDocument document) =>
        document.handler(CRDTFugueTextHandler.spec, 'text').value;

    await _waitUntil(
      () => clients.every((client) => client.peersValue.length == 2),
    );
    await _waitUntil(
      () =>
          documents.map(textOf).toSet().length == 1 &&
          textOf(documents.first).length == 9,
    );

    for (final client in clients) {
      client.dispose();
    }
    await _waitUntil(() => rtc.created.every((pc) => pc.closed));
    for (final document in documents) {
      document.dispose();
    }
  });
}
