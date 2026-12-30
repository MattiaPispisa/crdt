// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';
import 'package:webrtc_interface/webrtc_interface.dart'
    show RTCDataChannelState, RTCPeerConnectionState;

import '../helpers/elapse.dart';
import '../helpers/fake_signaling.dart';
import '../helpers/fake_webrtc.dart';

PeerId _peerId(int n) =>
    PeerId.parse('00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}');

const _candidateOfUnknownSession = '{"session": "s", "type": "candidate", '
    '"candidate": "c", "sdpMid": "0", "sdpMLineIndex": 0}';

const _closeTimeout = Duration(milliseconds: 100);

final _a = _peerId(1);
final _b = _peerId(2);

Matcher _failsWith(String message) => throwsA(
      isA<StateError>().having((e) => e.message, 'message', contains(message)),
    );

/// Lets pass more than the first redial delay of a client.
Future<void> _elapsePastRedial() => elapse(const Duration(seconds: 1));

/// A peer: its signaling channel, joined, and its connector.
class _Node {
  _Node(this.id, this.signaling, this.connector)
      : accepted = [],
        faults = [],
        _incoming = null {
    connector.faults.listen(faults.add);
  }

  final PeerId id;
  final FakeSignalingChannel signaling;
  final WebRtcPeerConnector connector;
  final List<IncomingPeerConnection> accepted;
  final List<SyncFault> faults;
  StreamSubscription<IncomingPeerConnection>? _incoming;

  void listen() => _incoming = connector.incoming.listen(accepted.add);

  Future<void> close() async {
    await connector.close();
    await _incoming?.cancel();
    await signaling.close();
  }
}

/// A client, its signaling and its faults.
class _Client {
  _Client(this.client, this.signaling) : faults = [] {
    client.faults.listen(faults.add);
  }

  final TransportPeerClient client;
  final FakeSignalingChannel signaling;
  final List<SyncFault> faults;

  /// Makes a local change, which goes to every linked peer.
  void write() =>
      client.document.handler(CRDTFugueTextHandler.spec, 'text').insert(0, 'x');
}

void main() {
  late FakeSignalingHub hub;
  late FakeRtc rtc;
  late List<_Node> nodes;
  late List<_Client> clients;

  /// A test in fake time, on an empty [hub] and [rtc].
  void peerTest(String description, Future<void> Function() body) {
    test(description, () {
      return inFakeTime(() async {
        hub = FakeSignalingHub();
        rtc = FakeRtc();
        nodes = [];
        clients = [];

        await body();

        await Future.wait(nodes.map((node) => node.close()));
        for (final client in clients) {
          client.client.dispose();
        }
        await settle();
        for (final client in clients) {
          client.client.document.dispose();
        }
      });
    });
  }

  Future<_Node> node(
    PeerId id, {
    Map<String, dynamic>? configuration,
    Duration dialTimeout = PeerProtocol.dialTimeout,
    bool listen = true,
    String? zone,
  }) async {
    final signaling = FakeSignalingChannel(hub);
    await signaling.join(room: 'doc', peerId: id);
    final connector = runZoned(
      () => WebRtcPeerConnector(
        signaling: signaling,
        createPeerConnection: rtc.create,
        configuration:
            configuration ?? WebRtcPeerConnector.defaultConfiguration,
        dialTimeout: dialTimeout,
        closeTimeout: _closeTimeout,
      ),
      zoneValues: {zoneProbe: zone},
    );
    final created = _Node(id, signaling, connector);
    if (listen) {
      created.listen();
    }
    nodes.add(created);
    return created;
  }

  /// A client on [platform], [rtc] by default, in the room of [hub].
  Future<_Client> client(int n, {FakeRtc? platform}) async {
    final document = CRDTDocument(documentId: 'doc', peerId: _peerId(n));
    final signaling = FakeSignalingChannel(hub);
    final created = _Client(
      TransportPeerClient(
        document: document,
        signaling: signaling,
        connector: WebRtcPeerConnector(
          signaling: signaling,
          createPeerConnection: (platform ?? rtc).create,
        ),
      ),
      signaling,
    );
    clients.add(created);
    await created.client.connect();
    return created;
  }

  /// Two clients linked to each other; the first one dialed.
  Future<(_Client, _Client)> linked() async {
    final a = await client(1);
    final b = await client(2);
    await settle();
    expect(a.client.peersValue, {_b});
    expect(b.client.peersValue, {_a});
    expect(a.faults, isEmpty);
    return (a, b);
  }

  List<String> typesFrom(PeerId from) => [
        for (final signal in hub.sent)
          if (signal.from == from) signalOf(signal.payload)['type'] as String,
      ];

  group('dial', () {
    peerTest('opens a data channel the other peer receives', () async {
      final a = await node(_a);
      final b = await node(_b);

      final connection = await a.connector.dial(_b);
      await settle();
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

    peerTest('passes the RTC configuration as it is', () async {
      const offline = {'iceServers': <Object>[]};
      final a = await node(_a, configuration: offline);
      await node(_b, configuration: offline);

      await a.connector.dial(_b);
      expect(rtc.configurations, [offline, offline]);
    });

    peerTest('sends the offer, then its candidates; queues remote candidates',
        () async {
      rtc.syncCandidates = true;
      final a = await node(_a);
      await node(_b);

      await a.connector.dial(_b);
      await settle();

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

    peerTest('a candidate with no text is not sent', () async {
      rtc.endOfCandidates = true;
      final a = await node(_a);
      final b = await node(_b);

      await a.connector.dial(_b);
      await settle();

      expect(typesFrom(_a), ['offer', 'candidate', 'candidate']);
      expect(typesFrom(_b), ['answer', 'candidate', 'candidate']);
      expect([...a.faults, ...b.faults], isEmpty);
    });

    peerTest('a candidate the signaling cannot send leaves the others',
        () async {
      hub.refuses = (payload) => payload.contains('candidate:0:0');
      final a = await node(_a);
      final b = await node(_b);

      final connection = await a.connector.dial(_b);
      await settle();

      expect(connection.isConnected, isTrue);
      expect(typesFrom(_a), ['offer', 'candidate']);
      expect([...a.faults, ...b.faults], isEmpty);
    });

    peerTest('times out, closes the peer connection and tells the other side',
        () async {
      rtc.connects = false;
      const dialTimeout = Duration(milliseconds: 100);
      final a = await node(_a, dialTimeout: dialTimeout);
      await node(_b);
      final start = clock.now();

      await expectLater(a.connector.dial(_b), throwsA(isA<TimeoutException>()));
      expect(clock.now().difference(start), dialTimeout);
      await settle();
      expect(rtc.created.map((pc) => pc.closed), [true, true]);
      expect(typesFrom(_a), contains('bye'));
      expect(rtc.created.first.disposeCalls, 1);
    });

    peerTest('fails when the peer connection cannot be created', () async {
      rtc.createError = StateError('no WebRTC');
      final a = await node(_a);

      await expectLater(a.connector.dial(_b), throwsStateError);
      expect(hub.sent, isEmpty);
    });

    peerTest('fails at once when the other side cannot read the offer',
        () async {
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
      await settle();
      expect(rtc.created.map((pc) => pc.closed), [true, true]);
    });

    peerTest('fails when the dialer cannot read the answer', () async {
      final a = await node(_a);
      await node(_b);
      final dial = a.connector.dial(_b);
      final error = rtc.answerError = StateError('bad answer');

      await expectLater(dial, throwsA(same(error)));
      expect(typesFrom(_a), contains('bye'));
    });

    peerTest('fails when the signaling channel cannot send', () async {
      final a = await node(_a);
      await a.signaling.leave();

      await expectLater(
        a.connector.dial(_b),
        _failsWith('join a room before sending'),
      );
      await settle();
      expect(rtc.created.single.closed, isTrue);
    });

    peerTest('fails when the peer connection fails before it opens', () async {
      final a = await node(_a);
      rtc.connects = false;
      await node(_b);
      final dial = a.connector.dial(_b);
      await settle();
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

    peerTest('fails when the channel closes before it opens', () async {
      final a = await node(_a);
      rtc.connects = false;
      await node(_b);
      final dial = a.connector.dial(_b);
      await settle();
      rtc.created.first.channels.single
          .setState(RTCDataChannelState.RTCDataChannelClosed);

      await expectLater(dial, _failsWith('closed before it opened'));
      await settle();
      expect(rtc.created.first.closed, isTrue);
    });
  });

  group('close', () {
    peerTest('closes the channel, waits for it, then the peer connections',
        () async {
      final a = await node(_a);
      final b = await node(_b);
      final connection = await a.connector.dial(_b);
      await settle();
      final remoteEnded = b.accepted.single.connection.incoming.toList();

      await connection.close();
      await remoteEnded;
      await settle();

      expect(rtc.log, hasLength(5));
      expect(rtc.log.first, startsWith('close channel'));
      // Both channels close before either peer connection.
      expect(rtc.log.sublist(1, 3), everyElement(endsWith('closed')));
      expect(rtc.log.sublist(3), unorderedEquals(['close pc 0', 'close pc 1']));
      expect(rtc.created.map((pc) => pc.disposeCalls), [1, 1]);
    });

    peerTest('a failed peer connection ends its connection', () async {
      final a = await node(_a);
      await node(_b);
      final connection = await a.connector.dial(_b);
      await settle();
      final ended = expectLater(
        connection.incoming,
        emitsInOrder([
          emitsError(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('RTCPeerConnectionStateFailed'),
            ),
          ),
          emitsDone,
        ]),
      );

      rtc.created.first.setConnectionState(
        RTCPeerConnectionState.RTCPeerConnectionStateFailed,
      );
      await ended;
      expect(a.faults, isEmpty);
      expect(connection.isConnected, isFalse);
      await settle();
      expect(rtc.created.map((pc) => pc.closed), [true, true]);
    });

    peerTest('a disconnected peer connection keeps its connection', () async {
      final a = await node(_a);
      final b = await node(_b);
      final connection = await a.connector.dial(_b);
      await settle();

      // It can still recover.
      rtc.created.first.setConnectionState(
        RTCPeerConnectionState.RTCPeerConnectionStateDisconnected,
      );
      await settle();
      expect(connection.isConnected, isTrue);
      expect(rtc.created.map((pc) => pc.closed), [false, false]);

      final atB = b.accepted.single.connection.incoming.first;
      await connection.send([1]);
      expect(await atB, [1]);
    });

    peerTest('a closed peer connection ends its connection, with no error',
        () async {
      final a = await node(_a);
      final b = await node(_b);
      final connection = await a.connector.dial(_b);
      await settle();
      final ended = connection.incoming.toList();

      rtc.created.first.setConnectionState(
        RTCPeerConnectionState.RTCPeerConnectionStateClosed,
      );
      expect(await ended, isEmpty);
      expect(connection.isConnected, isFalse);
      await settle();
      expect(rtc.created.map((pc) => pc.closed), [true, true]);
      expect([...a.faults, ...b.faults], isEmpty);
    });

    peerTest(
        'a channel that never reports closed still frees the peer connection',
        () async {
      final a = await node(_a);
      await node(_b);
      final connection = await a.connector.dial(_b);
      await settle();
      rtc.created.first.channels.single.closesSilently = true;

      final start = clock.now();
      await connection.close();
      expect(clock.now().difference(start), _closeTimeout);
      expect(rtc.created.first.closed, isFalse);
      await settle();
      expect(rtc.created.first.closed, isTrue);
    });

    peerTest(
        'closing the connector fails a pending dial and closes the open ones',
        () async {
      final a = await node(_a);
      await node(_b);
      final open = await a.connector.dial(_b);
      await settle();
      rtc.connects = false;
      final pending = a.connector.dial(_b);
      await settle();
      expect(rtc.created, hasLength(4));

      await a.connector.close();
      await expectLater(pending, throwsStateError);
      expect(open.isConnected, isFalse);
      expect(rtc.created.every((pc) => pc.closed), isTrue);
      await expectLater(a.connector.dial(_b), throwsStateError);
      // `close` again is a no-op.
      await a.connector.close();
    });

    peerTest('a peer connection created after close is closed at once',
        () async {
      final a = await node(_a);
      final dial = a.connector.dial(_b);
      // Before `createPeerConnection` completes.
      await a.connector.close();

      await expectLater(dial, throwsStateError);
      await settle();
      expect(rtc.created.single.closed, isTrue);
      expect(rtc.created.single.channels, isEmpty);
      expect(hub.sent, isEmpty);
    });

    peerTest('a connector closed before anyone listened still closes',
        () async {
      final a = await node(_a, listen: false);
      await a.connector.close();
      await expectLater(a.connector.dial(_b), throwsStateError);
    });

    peerTest('a peer connection created while its session closes closes once',
        () async {
      // `createPeerConnection` may end in any microtask of the close.
      for (var delay = 0; delay < 10; delay++) {
        final created = Completer<void>();
        rtc.createGate = created.future;
        final a = await node(_a);
        a.connector.dial(_b).ignore();
        await settle();

        final closing = a.connector.close();
        for (var i = 0; i < delay; i++) {
          await Future<void>.value();
        }
        created.complete();
        await closing;
      }
      await settle();
      expect(rtc.created.map((pc) => pc.disposeCalls), List.filled(10, 1));
    });

    peerTest('a data channel created after close is closed at once', () async {
      final channelCreated = Completer<void>();
      rtc.channelGate = channelCreated.future;
      final a = await node(_a);
      final dial = a.connector.dial(_b);
      await settle();
      expect(rtc.created.single.channelInits, hasLength(1));

      await a.connector.close();
      await expectLater(dial, throwsStateError);
      channelCreated.complete();
      await settle();
      expect(rtc.created.single.channels.single.closeCalls, 1);
      expect(hub.sent, isEmpty);
    });

    for (final (role, n) in [('dials', 1), ('is dialed', 2)]) {
      peerTest(
          'a client that $role tells the other peer when it is disposed '
          'before the connection opens', () async {
        rtc.connects = false;
        await client(1);
        await client(2);
        await settle();
        expect(rtc.created.map((pc) => pc.closed), [false, false]);

        clients[n - 1].client.dispose();
        await settle();
        expect(typesFrom(_peerId(n)).last, 'bye');
        expect(rtc.created.map((pc) => pc.closed), [true, true]);
      });
    }
  });

  group('signals', () {
    peerTest(
        'that are unreadable are faults without their content; of unknown '
        'sessions, ignored', () async {
      final b = await node(_b);
      for (final (payload, isFault) in [
        ('secret', true),
        ('[]', true),
        ('{"type": "offer", "sdp": "x"}', true),
        ('{"session": "s", "type": "offer"}', true),
        ('{"session": "s", "type": "candidate", "candidate": 1}', true),
        // From a later version.
        ('{"session": "s", "type": "unknown"}', false),
        ('{"session": "s", "type": "answer", "sdp": "x"}', false),
        (_candidateOfUnknownSession, false),
        ('{"session": "s", "type": "bye"}', false),
      ]) {
        b.faults.clear();
        b.signaling.inject(_a, payload);
        await settle();
        expect(
          b.faults.map((fault) => fault.kind),
          isFault ? [SyncFaultKind.data] : isEmpty,
          reason: payload,
        );
        for (final fault in b.faults) {
          expect(fault.reason, contains('$_a'));
          expect(fault.stackTrace, isNotNull);
          expect('$fault', isNot(contains('secret')));
        }
      }
      expect(rtc.created, isEmpty);
    });

    peerTest('that repeat an offer or an answer are ignored', () async {
      final a = await node(_a);
      final b = await node(_b);
      final connection = await a.connector.dial(_b);
      await settle();

      String sent(String type) => hub.sent
          .firstWhere((signal) => signalOf(signal.payload)['type'] == type)
          .payload;
      b.signaling.inject(_a, sent('offer'));
      a.signaling.inject(_b, sent('answer'));
      await settle();

      expect(rtc.created, hasLength(2));
      expect(b.accepted, hasLength(1));
      expect(connection.isConnected, isTrue);
      expect([...a.faults, ...b.faults], isEmpty);
    });

    peerTest('an offer while dialing the same peer opens a second connection',
        () async {
      final a = await node(_a);
      final b = await node(_b);

      final both = await Future.wait([
        a.connector.dial(_b),
        b.connector.dial(_a),
      ]);
      await settle();

      expect(both.every((c) => c.isConnected), isTrue);
      expect(a.accepted.single.peerId, _b);
      expect(b.accepted.single.peerId, _a);
      expect(rtc.created, hasLength(4));
    });

    peerTest('a newer offer from a peer replaces its pending one', () async {
      rtc.connects = false;
      final a = await node(_a);
      final b = await node(_b);
      final first = a.connector.dial(_b);
      await settle();
      expect(typesFrom(_b), contains('answer'));
      a.connector.dial(_b).ignore();

      await expectLater(
        first,
        throwsA(
          isA<StateError>()
              .having((e) => e.message, 'message', contains('dropped')),
        ),
      );
      // The peer connections of the first offer close; the second waits.
      await settle();
      expect(rtc.created.map((pc) => pc.closed), [true, true, false, false]);
      expect(b.accepted, isEmpty);
    });

    peerTest('a second data channel on an accepted session is closed',
        () async {
      rtc.extraChannel = true;
      final a = await node(_a);
      await node(_b);

      await a.connector.dial(_b);
      await settle();
      expect(rtc.accepted.map((channel) => channel.closeCalls), [0, 1]);
    });

    peerTest('that arrive after close are ignored', () async {
      final a = await node(_a);
      final b = await node(_b);
      final late = await node(_peerId(3), listen: false);
      rtc.connects = false;

      await b.connector.close();
      await late.connector.close();
      late.listen();
      for (final closed in [_b, late.id]) {
        a.connector.dial(closed).ignore();
      }
      await settle();

      expect(typesFrom(_a).where((type) => type == 'offer'), hasLength(2));
      // The two dialers only.
      expect(rtc.created, hasLength(2));
      expect(b.signaling.hasPayloadListener, isFalse);
      expect(late.signaling.hasPayloadListener, isFalse);
    });

    peerTest('platform callbacks run in the zone of the connector', () async {
      Future<_Node> inZone(PeerId id) => node(id, zone: 'connector');
      final a = await inZone(_a);
      await inZone(_b);

      // The fakes call back from the root zone, like `dart_webrtc`.
      await a.connector.dial(_b);
      await settle();

      // `onIceCandidate`, on both sides.
      expect(
        hub.sent
            .where((s) => signalOf(s.payload)['type'] == 'candidate')
            .map((s) => s.zone),
        List.filled(4, 'connector'),
      );
      // `onDataChannel`: what it starts on the channel.
      expect(rtc.accepted.single.thresholdZone, 'connector');

      // `onConnectionState`: the bye of a connection that fails.
      rtc.connects = false;
      final dial = a.connector.dial(_b);
      await settle();
      rtc.created[2].setConnectionState(
        RTCPeerConnectionState.RTCPeerConnectionStateFailed,
      );
      await expectLater(dial, throwsStateError);

      final bye = hub.sent.singleWhere(
        (signal) => signalOf(signal.payload)['type'] == 'bye',
      );
      expect(bye.zone, 'connector');
    });
  });

  group('faults', () {
    peerTest('a send that throws before the channel closes is none', () async {
      final (a, b) = await linked();
      final channel = rtc.created.first.channels.single
        ..sendError = 'InvalidStateError';

      a.write();
      await settle();
      expect(a.faults, isEmpty);
      expect(channel.state, RTCDataChannelState.RTCDataChannelOpen);
      channel
        ..setState(RTCDataChannelState.RTCDataChannelClosed)
        ..remote!.setState(RTCDataChannelState.RTCDataChannelClosed);

      // The first peer dials again.
      await _elapsePastRedial();
      expect(rtc.created, hasLength(4));
      expect(a.client.peersValue, {_b});
      expect(a.faults, isEmpty);
      expect(b.faults, isEmpty);
    });

    peerTest('a failed offer is one of the client, with cause and stack trace',
        () async {
      final offline = FakeRtc()..createError = 'no WebRTC';
      final a = await client(1, platform: offline);
      await client(2);
      await settle();

      final fault = a.faults.single;
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.error, 'no WebRTC');
      expect('${fault.stackTrace}', contains('platform stack'));
    });

    peerTest('a failed accept is one, with the peer, cause and stack trace',
        () async {
      rtc.remoteDescriptionError = 'bad sdp';
      final a = await node(_a);
      final b = await node(_b);

      await expectLater(a.connector.dial(_b), throwsStateError);
      await settle();
      expect(a.faults, isEmpty);
      final fault = b.faults.single;
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.reason, contains('$_a'));
      expect(fault.error, 'bad sdp');
      expect('${fault.stackTrace}', contains('platform stack'));
    });

    peerTest(
        'a connection the dialer drops before it opens is one of the acceptor',
        () async {
      rtc.connects = false;
      final a = await node(_a, dialTimeout: const Duration(milliseconds: 100));
      final b = await node(_b);

      await expectLater(a.connector.dial(_b), throwsA(isA<TimeoutException>()));
      await settle();
      expect(a.faults, isEmpty);
      expect(b.faults.single.kind, SyncFaultKind.connection);
      expect('${b.faults.single.error}', contains('dropped'));
      expect(b.faults.single.stackTrace, isNotNull);
    });

    peerTest(
        'an accept that a newer offer replaces, or that close ends, is none',
        () async {
      rtc.connects = false;
      final a = await node(_a);
      final b = await node(_b);
      a.connector.dial(_b).ignore();
      await settle();
      expect(typesFrom(_b), contains('answer'));
      a.connector.dial(_b).ignore();
      await settle();
      expect(typesFrom(_b).where((type) => type == 'answer'), hasLength(2));
      expect(rtc.created[1].closed, isTrue);

      await b.connector.close();
      expect(b.faults, isEmpty);
    });

    peerTest('a refused candidate is one, and the others connect', () async {
      rtc
        ..candidateError = 'bad candidate'
        ..refusedCandidate = 'candidate:0:0';
      final a = await node(_a);
      final b = await node(_b);

      await a.connector.dial(_b);
      await settle();
      expect(a.faults, isEmpty);
      final fault = b.faults.single;
      expect(fault.kind, SyncFaultKind.connection);
      expect(fault.reason, contains('$_a'));
      expect(fault.error, 'bad candidate');
      expect('${fault.stackTrace}', contains('platform stack'));
    });

    peerTest('a candidate refused after its connection closed is none',
        () async {
      final gate = Completer<void>();
      rtc
        ..candidateError = 'bad candidate'
        ..refusedCandidate = 'candidate:0:0'
        ..refusedCandidateGate = gate.future;
      final a = await node(_a);
      final b = await node(_b);
      final connection = await a.connector.dial(_b);
      await settle();

      await connection.close();
      await settle();
      expect(rtc.created[1].closed, isTrue);
      gate.complete();
      await settle();
      expect([...a.faults, ...b.faults], isEmpty);
    });

    peerTest('an open connection that fails during a local change is one',
        () async {
      final (a, _) = await linked();
      rtc.created.first.channels.single.sendError = 'InvalidStateError';

      a.write();
      await pumpEventQueue();
      rtc.created.first.setConnectionState(
        RTCPeerConnectionState.RTCPeerConnectionStateFailed,
      );
      a.write();

      await _elapsePastRedial();
      expect(rtc.created, hasLength(4));
      expect(a.client.peersValue, {_b});
      final fault = a.faults.single;
      expect(fault.kind, SyncFaultKind.connection);
      expect('${fault.error}', contains('RTCPeerConnectionStateFailed'));
      expect(fault.stackTrace, isNotNull);
    });

    for (final (n, signal) in [(1, 'offer'), (2, 'answer')]) {
      peerTest('with the signaling down, the $signal not sent is none',
          () async {
        const lost = SyncFault(reason: 'signaling', error: 'down');
        final gate = Completer<void>();
        final held = FakeRtc()..createGate = gate.future;
        final a = await client(1, platform: n == 1 ? held : null);
        final b = await client(2, platform: n == 2 ? held : null);
        await settle();
        expect(typesFrom(_a), n == 1 ? isEmpty : contains('offer'));

        final waiting = n == 1 ? a : b;
        waiting.signaling.goDown(lost);
        gate.complete();
        await _elapsePastRedial();
        expect(held.created, isNotEmpty);
        expect(held.created.map((pc) => pc.closed), everyElement(isTrue));
        expect(typesFrom(_peerId(n)), isEmpty);
        expect(waiting.faults, [lost]);
      });
    }
  });
}
