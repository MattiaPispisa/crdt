// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/relay_server.dart';
import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:greyhound_worker/greyhound_worker.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import 'utils/fake_socket.dart';
import 'utils/fake_worker.dart';

const _silenceLimit = Duration(seconds: 150);
final _peerA = PeerId.parse('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
final _peerB = PeerId.parse('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
final _peerC = PeerId.parse('cccccccc-cccc-4ccc-8ccc-cccccccccccc');

Opening _rebuildHello(Map<String, dynamic> json) {
  final hello = RelayHelloMessage.fromJson(json);
  return Opening(hello, hello.author);
}

Opening _rebuildJoin(Map<String, dynamic> json) {
  final join = SignalingJoinMessage.fromJson(json);
  return Opening(
    SignalingJoinMessage(
      documentId: join.documentId,
      peerId: join.peerId,
      protocolVersion: join.protocolVersion,
    ),
    join.peerId,
  );
}

class _RelayApp {
  _RelayApp(FakeTime time, {bool savesAddress = false})
      : store = InMemoryRelayStore(),
        errors = [] {
    worker = FakeWorker(
      time,
      () => HibernatingRoom(
        createHost: (room) => createHost(room),
        openingType: RelayMessageType.relayHello.value,
        rebuildOpening: _rebuildHello,
        presenceType: AwarenessMessageType.awarenessUpdate.value,
        silenceLimit: _silenceLimit,
        savesAddress: savesAddress,
        onError: (error, _) => errors.add(error),
      ),
    );
  }

  late final FakeWorker worker;
  final List<Object> errors;
  RelayStore store;
  late SessionHostServer<ClientSession> Function(HibernatingRoom room)
      createHost = (_) => RelaySessionHost(
            store: store,
            plugins: [ServerAwarenessPlugin()],
          );

  Future<FakeSocket> join(String sessionId, PeerId author) async {
    final socket = await worker.connect(sessionId);
    await worker.send(socket, _hello(author));
    return socket;
  }

  Future<void> push(FakeSocket socket, String change) => worker.send(
        socket,
        RelayPushMessage(documentId: 'room', changes: [change]),
      );

  Future<void> show(FakeSocket socket, String sessionId, Object? cursor) =>
      worker.send(socket, _presence(sessionId, cursor));
}

class _SignalingApp {
  _SignalingApp(FakeTime time, {this.maxPeers = 8})
      : errors = [],
        authorize = ((room, peerId, token) => true) {
    worker = FakeWorker(
      time,
      () => HibernatingRoom(
        createHost: (room) {
          current = room;
          return SignalingHost(
            maxPeers: maxPeers,
            authorize: (room, peerId, token) => authorize(room, peerId, token),
          );
        },
        openingType: SignalingMessageType.signalingJoin.value,
        rebuildOpening: _rebuildJoin,
        silenceLimit: _silenceLimit,
        onError: (error, _) => errors.add(error),
      ),
    );
  }

  late final FakeWorker worker;
  final int maxPeers;
  final List<Object> errors;
  SignalingAuthorize authorize;
  late HibernatingRoom current;

  Future<FakeSocket> join(String sessionId, PeerId peerId) async {
    final socket = await worker.connect(sessionId);
    await worker.send(socket, _join(peerId));
    return socket;
  }

  Future<void> signal(FakeSocket socket, PeerId to, String payload) =>
      worker.send(
        socket,
        SignalingSignalMessage(documentId: 'room', to: to, payload: payload),
      );
}

RelayHelloMessage _hello(PeerId author, {bool acceptsFragments = false}) =>
    RelayHelloMessage(
      documentId: 'room',
      author: author,
      acceptsFragments: acceptsFragments,
    );

SignalingJoinMessage _join(PeerId peerId, {String? token}) =>
    SignalingJoinMessage(documentId: 'room', peerId: peerId, token: token);

AwarenessUpdateMessage _presence(
  String clientId,
  Object? cursor, {
  String documentId = 'room',
}) =>
    AwarenessUpdateMessage(
      documentId: documentId,
      state: ClientAwareness(clientId: clientId, metadata: {'cursor': cursor}),
    );

Object? _savedCursor(FakeSocket socket) {
  final presence = socket.saved['presence'] as Map<String, dynamic>?;
  final state = presence?['state'] as Map<String, dynamic>?;
  return (state?['metadata'] as Map<String, dynamic>?)?['cursor'];
}

void _expectAllClosed(List<FakeSocket> sockets) {
  for (final socket in sockets) {
    expect(socket.isClosed, isTrue);
    expect(socket.written.last, isNull);
  }
}

class _FailingStore extends InMemoryRelayStore {
  @override
  Future<RelaySnapshotRecord?> getSnapshot(String roomId) async =>
      throw StateError('store');
}

class _SpyStore extends InMemoryRelayStore {
  _SpyStore(this.isRestoring);

  final bool Function() isRestoring;
  final List<bool> reads = [];

  @override
  Future<RelaySnapshotRecord?> getSnapshot(String roomId) {
    reads.add(isRestoring());
    return super.getSnapshot(roomId);
  }
}

class _ThrowingHost extends RelaySessionHost {
  _ThrowingHost(this.failingId);

  final String failingId;

  @override
  RelayClientSession? acceptConnection(
    TransportConnection connection, {
    String? sessionId,
  }) =>
      sessionId == failingId
          ? throw StateError('accept')
          : super.acceptConnection(connection, sessionId: sessionId);
}

void main() {
  group('restore', () {
    test('sends nothing and keeps the session ids', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        final b = await app.join('id-b', _peerB);
        app.worker.hibernate();

        await app.worker.connect('id-c');
        expect(a.sent, isEmpty);
        expect(b.sent, isEmpty);

        await app.push(a, 'change');
        expect(b.received<RelayChangesMessage>().single.changes, ['change']);
        expect(b.received<RelayChangesMessage>().single.from, 'id-a');
        expect(a.received<RelayAckMessage>(), hasLength(1));
      });
    });

    test('keeps the saved presences, and passes the new ones on', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        final b = await app.join('id-b', _peerB);
        await app.show(a, 'id-a', 1);
        await app.show(a, 'id-a', 2);
        app.worker.hibernate();

        await app.show(b, 'id-b', 3);
        expect(
          a.received<AwarenessUpdateMessage>().single.state.metadata,
          {'cursor': 3},
        );

        final c = await app.join('id-c', _peerC);
        final states =
            c.received<AwarenessStateMessage>().last.awareness.states;
        expect(states['id-a']?.metadata, {'cursor': 2});
        expect(states['id-b']?.metadata, {'cursor': 3});
      });
    });

    test('forwards a signal after it, and tells no peer', () async {
      await fakeTime((time) async {
        final app = _SignalingApp(time);
        final a = await app.join('id-a', _peerA);
        final b = await app.join('id-b', _peerB);
        app.worker.hibernate();

        await app.signal(a, _peerB, 'offer');

        expect(a.sent, isEmpty);
        final signal = b.messages.single as SignalingSignalMessage;
        expect(signal.payload, 'offer');
        expect(signal.from, _peerA);
      });
    });

    test('keeps a socket that has not opened yet', () async {
      await fakeTime((time) async {
        final app = _SignalingApp(time);
        final a = await app.join('id-a', _peerA);
        final waiting = await app.worker.connect('id-b');
        app.worker.hibernate();

        await app.worker.send(waiting, _join(_peerB));

        expect(waiting.received<SignalingJoinedMessage>(), hasLength(1));
        expect(a.received<SignalingPeerJoinedMessage>(), hasLength(1));
      });
    });

    test('says that it runs, and ends', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final stores = <_SpyStore>[];
        app.createHost = (room) {
          stores.add(_SpyStore(() => room.isRestoring));
          return RelaySessionHost(store: stores.last);
        };
        await app.join('id-a', _peerA);
        app.worker.hibernate();
        await app.join('id-b', _peerB);

        final reads = stores.last.reads;
        expect(reads.first, isTrue);
        expect(reads.last, isFalse);
        expect(app.worker.room.isRestoring, isFalse);
      });
    });

    test('closes only a socket without an attachment', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        final b = await app.join('id-b', _peerB);
        final leaving = FakeSocket();
        app.worker
          ..hibernate()
          ..listed.insert(0, leaving);

        await app.push(a, 'change');

        expect(leaving.closes, 1);
        expect(a.isClosed, isFalse);
        expect(b.received<RelayChangesMessage>(), hasLength(1));
      });
    });

    test('closes every socket when an attachment is broken', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        final broken = FakeSocket(attachment: 'broken');
        final b = await app.join('id-b', _peerB);
        app.worker
          ..hibernate()
          ..listed.insert(1, broken);

        await app.push(a, 'change');

        _expectAllClosed([a, broken, b]);
        expect(app.worker.room.isRestoring, isFalse);
        expect(app.errors, hasLength(1));
      });
    });

    test('closes every socket when an opening is refused', () async {
      await fakeTime((time) async {
        final app = _SignalingApp(time);
        final a = await app.join('id-a', _peerA);
        final b = await app.join('id-b', _peerB);
        app
          ..worker.hibernate()
          ..authorize = (_, peerId, __) => peerId != _peerB;

        await app.signal(a, _peerB, 'offer');

        _expectAllClosed([a, b]);
        expect(app.worker.room.isRestoring, isFalse);
      });
    });

    test('closes every socket when the host fails on an opening', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        final waiting = await app.worker.connect('id-b');
        app
          ..worker.hibernate()
          ..store = _FailingStore();

        await app.push(a, 'change');

        _expectAllClosed([a, waiting]);
      });
    });

    test('closes every socket when the host throws', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        final b = await app.join('id-b', _peerB);
        app
          ..worker.hibernate()
          ..createHost = (_) => _ThrowingHost('id-b');

        await app.push(a, 'change');

        _expectAllClosed([a, b]);
        expect(app.worker.room.isRestoring, isFalse);
        expect('${app.errors.single}', contains('accept'));
      });
    });

    test('closes every socket when the app cannot create the host', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        app
          ..worker.hibernate()
          ..createHost = (_) => throw StateError('create');

        final b = await app.worker.connect('id-b');

        _expectAllClosed([a, b]);
        expect(app.errors, hasLength(2));
      });
    });

    test('closes every socket when a session id repeats', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        final twin = FakeSocket(attachment: a.attachment);
        app.worker
          ..hibernate()
          ..listed.add(twin);

        await app.push(a, 'change');

        _expectAllClosed([a, twin]);
      });
    });

    test('takes a new client after it closed every socket', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        app.worker
          ..hibernate()
          ..listed.add(FakeSocket(attachment: 'broken'));
        await app.push(a, 'change');

        final c = await app.join('id-c', _peerC);
        await app.worker.disconnect(a, stillListed: true);
        expect(c.isClosed, isFalse);

        app.worker.hibernate();
        await app.push(c, 'change');
        expect(c.isClosed, isFalse);
        expect(c.received<RelayAckMessage>(), hasLength(1));
      });
    });
  });

  group('saved opening', () {
    test('holds only the known fields', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.worker.connect('id-a');

        await app.worker.sendBytes(
          a,
          utf8.encode(
            jsonEncode({
              ..._hello(_peerA).toJson(),
              'unknown': 'x' * FakeSocket.maxAttachment,
            }),
          ),
        );

        expect(a.isClosed, isFalse);
        expect(a.saved['opening'], _hello(_peerA).toJson());
      });
    });

    test('is never the one of a refused join', () async {
      await fakeTime((time) async {
        final app = _SignalingApp(time)..authorize = (_, __, ___) => false;

        final a = await app.join('id-a', _peerA);

        expect(a.isClosed, isTrue);
        expect(a.attachment, isNull);
        expect(a.written.nonNulls, everyElement(isNot(contains('opening'))));
      });
    });

    test('never holds a token that the app leaves out', () async {
      await fakeTime((time) async {
        final app = _SignalingApp(time);
        final a = await app.worker.connect('id-a');

        await app.worker.send(a, _join(_peerA, token: 'secret'));

        expect(a.saved['opening'], isNotNull);
        expect(a.written.nonNulls, everyElement(isNot(contains('secret'))));
      });
    });

    test('is the first one, when a second join follows', () async {
      await fakeTime((time) async {
        final app = _SignalingApp(time);
        final a = await app.worker.connect('id-a');

        await app.worker.sendTogether(a, [_join(_peerA), _join(_peerB)]);
        await app.worker.send(a, _join(_peerC));

        expect(a.saved['opening'], _join(_peerA).toJson());
      });
    });

    test('is the first one, when the host accepts a second hello', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.worker.connect('id-a');
        final second = _hello(_peerA, acceptsFragments: true);

        await app.worker.sendTogether(a, [_hello(_peerA), second]);
        expect(a.saved['opening'], _hello(_peerA).toJson());

        await app.worker.send(a, second);
        expect(a.saved['opening'], _hello(_peerA).toJson());
        expect(a.received<RelayWelcomeMessage>(), hasLength(3));
      });
    });

    test('is the valid one after an unreadable one', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.worker.connect('id-a');

        await app.worker.sendBytes(
          a,
          utf8.encode('{"type":20,"documentId":"room","author":"nobody"}'),
        );
        expect(a.isClosed, isFalse);
        expect(a.saved.containsKey('opening'), isFalse);
        expect(
          a.received<ErrorMessage>().single.code,
          Protocol.errorInvalidMessage,
        );
        expect(app.errors, isEmpty);

        await app.worker.send(a, _hello(_peerA));
        expect(a.saved['opening'], _hello(_peerA).toJson());
      });
    });

    test('is missing for a fragmented one: the socket closes', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.worker.connect('id-a');

        for (final fragment in _split(_hello(_peerA))) {
          await app.worker.sendBytes(a, fragment);
        }

        _expectAllClosed([a]);
      });
    });
  });

  group('saved presence', () {
    test('is not replaced by one that the host refuses', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        await app.show(a, 'id-a', 1);

        await app.show(a, 'id-b', 2);
        expect(_savedCursor(a), 1);

        await app.worker
            .send(a, _presence('id-a', 3, documentId: 'another room'));
        expect(_savedCursor(a), 1);
      });
    });

    test('is missing before the opening', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.worker.connect('id-a');

        await app.show(a, 'id-a', 1);

        expect(a.saved.containsKey('presence'), isFalse);
        expect(app.errors, isEmpty);
      });
    });

    test('is dropped when it is too large', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        final b = await app.join('id-b', _peerB);
        await app.show(a, 'id-a', 1);

        await app.show(a, 'id-a', 'x' * FakeSocket.maxAttachment);

        expect(a.isClosed, isFalse);
        expect(a.saved['opening'], isNotNull);
        expect(a.saved.containsKey('presence'), isFalse);

        app.worker.hibernate();
        await app.push(a, 'change');
        expect(b.received<RelayChangesMessage>(), hasLength(1));
      });
    });
  });

  group('data of the app', () {
    test('belongs to the current connection, and survives', () async {
      await fakeTime((time) async {
        final app = _SignalingApp(time);
        app.authorize = (_, peerId, __) async {
          await null;
          app.current.currentConnection!.putData('peer', '$peerId');
          return true;
        };
        await app.join('id-a', _peerA);
        await app.join('id-b', _peerB);

        app
          ..worker.hibernate()
          ..authorize = (_, __, ___) => true;
        await app.worker.connect('id-c');

        expect(
          {
            for (final connection in app.current.connections)
              connection.sessionId: connection.data['peer'],
          },
          {'id-a': '$_peerA', 'id-b': '$_peerB', 'id-c': null},
        );
      });
    });

    test('has no current connection outside of a connection', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final seen = <RoomConnection?>[];
        app.createHost = (room) {
          final host = RelaySessionHost();
          host.serverEvents.listen((_) => seen.add(room.currentConnection));
          return host;
        };

        await app.join('id-a', _peerA);

        expect(seen, isNotEmpty);
        expect(seen, everyElement(isNull));
      });
    });

    test('lists only the open connections', () async {
      await fakeTime((time) async {
        final app = _SignalingApp(time);
        final a = await app.join('id-a', _peerA);
        await app.join('id-b', _peerB);

        await app.worker.disconnect(a);

        expect(
          app.current.connections.map((connection) => connection.sessionId),
          ['id-b'],
        );
      });
    });

    test('has the address only when the app asks for it', () async {
      await fakeTime((time) async {
        final asks = _RelayApp(time, savesAddress: true);
        final a = await asks.worker.connect('id-a', address: '1.2.3.4');
        expect(a.saved['address'], '1.2.3.4');
        expect(asks.worker.room.connections.single.address, '1.2.3.4');

        final doesNot = _RelayApp(time);
        final b = await doesNot.worker.connect('id-b', address: '1.2.3.4');
        expect(b.attachment, isNot(contains('1.2.3.4')));
        expect(doesNot.worker.room.connections.single.address, isNull);
      });
    });
  });

  group('close', () {
    test('that wakes the room reaches the others', () async {
      await fakeTime((time) async {
        final app = _SignalingApp(time);
        final a = await app.join('id-a', _peerA);
        final b = await app.join('id-b', _peerB);
        app.worker.hibernate();

        // Not in getWebSockets() any more.
        await app.worker.disconnect(a);

        final left = b.messages.single as SignalingPeerLeftMessage;
        expect(left.peerId, _peerA);
        expect(a.attachment, isNull);
      });
    });

    test('has no effect without an attachment, nor twice', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        final b = await app.join('id-b', _peerB);
        app.worker.hibernate();
        await app.worker.disconnect(a);
        b.sent.clear();

        await app.worker.disconnect(a);
        await app.worker.disconnect(FakeSocket());
        await app.push(a, 'late');
        await app.push(FakeSocket(), 'late');

        expect(b.sent, isEmpty);
        expect(b.isClosed, isFalse);
        expect(app.errors, isEmpty);
      });
    });

    test('of an unknown socket with an attachment closes them all', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        final b = await app.join('id-b', _peerB);
        final c = await app.join('id-c', _peerC);
        app.worker
          ..hibernate()
          ..listed.remove(b);
        await app.worker.disconnect(a);
        expect(c.isClosed, isFalse);

        await app.worker.disconnect(b);

        _expectAllClosed([b, c]);
      });
    });

    test('is the same for a message of such a socket', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        final b = await app.join('id-b', _peerB);
        app.worker
          ..hibernate()
          ..listed.remove(b);
        await app.push(a, 'change');

        await app.push(b, 'change');

        _expectAllClosed([a, b]);
      });
    });
  });

  group('silent sockets', () {
    test('close when another one opens, before its opening', () async {
      await fakeTime((time) async {
        final app = _SignalingApp(time, maxPeers: 2);
        final silent = await app.join('id-a', _peerA);
        final waiting = await app.worker.connect('id-x');
        final b = await app.join('id-b', _peerB);
        await time.elapse(_silenceLimit, step: _silenceLimit);
        await app.signal(b, _peerA, 'alive');
        app.worker.hibernate();
        await time.elapse(const Duration(seconds: 1));

        final c = await app.worker.connect('id-c');
        expect(silent.isClosed, isFalse);
        await app.worker.send(c, _join(_peerC));

        _expectAllClosed([silent, waiting]);
        // The room holds two peers: the place was free in time.
        expect(c.received<SignalingJoinedMessage>().single.peers, [_peerB]);
        expect(b.messages, [
          isA<SignalingPeerLeftMessage>(),
          isA<SignalingPeerJoinedMessage>(),
        ]);
      });
    });

    test('stay up to the limit, and when no other one opens', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final silent = await app.join('id-a', _peerA);
        final b = await app.worker.connect('id-b');
        await time.elapse(_silenceLimit, step: _silenceLimit);
        await app.worker.send(b, _hello(_peerB));
        expect(silent.isClosed, isFalse);

        await time.elapse(_silenceLimit, step: _silenceLimit);
        await app.push(b, 'change');
        await app.worker.send(b, _hello(_peerB));
        expect(silent.isClosed, isFalse);
      });
    });
  });

  group('timers', () {
    test('no periodic one runs, before and after a restore', () async {
      await fakeTime((time) async {
        time.run(() => RelaySessionHost().acceptConnection(_Connection()));
        expect(time.async.periodicTimerCount, 1);

        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        expect(time.async.periodicTimerCount, 1);

        app.worker.hibernate();
        await app.push(a, 'change');
        expect(time.async.periodicTimerCount, 1);
        expect(time.async.nonPeriodicTimerCount, 0);
      });
    });

    test('the others of the host still run', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time)..store = _FailingStore();
        final a = await app.join('id-a', _peerA);
        expect(a.isClosed, isFalse);

        await time.elapse(
          const Duration(seconds: 10),
          step: const Duration(seconds: 1),
        );

        _expectAllClosed([a]);
      });
    });

    test('a fragment keeps the room awake for 60 seconds', () async {
      await fakeTime((time) async {
        final app = _RelayApp(time);
        final a = await app.join('id-a', _peerA);
        final first = _split(_presence('id-a', 1), pieces: 3);
        const step = Duration(seconds: 1);
        expect(time.async.nonPeriodicTimerCount, 0);

        await app.worker.sendBytes(a, first[0]);
        expect(time.async.nonPeriodicTimerCount, 1);
        await time.elapse(const Duration(seconds: 40), step: step);

        await app.worker.sendBytes(a, first[1]);
        expect(time.async.nonPeriodicTimerCount, 1);
        await time.elapse(const Duration(seconds: 59), step: step);
        expect(time.async.nonPeriodicTimerCount, 1);

        await time.elapse(const Duration(seconds: 1), step: step);
        expect(time.async.nonPeriodicTimerCount, 0);
      });
    });
  });

  group('errors', () {
    test('that nothing handles go to the app', () async {
      await fakeTime((time) async {
        final app = _SignalingApp(time);
        final error = StateError('unhandled');
        app.authorize = (_, __, ___) {
          unawaited(Future<void>.error(error));
          return true;
        };

        final a = await app.join('id-a', _peerA);

        expect(app.errors, [same(error)]);
        expect(a.received<SignalingJoinedMessage>(), hasLength(1));
      });
    });

    test('cross from one connection to another', () async {
      await fakeTime((time) async {
        final app = _SignalingApp(time);
        final gate = time.run(Completer<void>.new);
        Future<bool>? first;
        app.authorize = (_, __, ___) =>
            first ??= gate.future.then((_) => throw StateError('refused'));
        final a = await app.join('id-a', _peerA);
        final b = await app.join('id-b', _peerB);

        time.run(gate.complete);
        await time.flush();

        _expectAllClosed([a, b]);
        expect(app.errors, isEmpty);
      });
    });

    test('never leave the room, even from sockets and from the app', () async {
      await fakeTime((time) async {
        final room = time.run(
          () => HibernatingRoom(
            createHost: (_) => throw StateError('create'),
            openingType: 1,
            rebuildOpening: (_) => throw StateError('rebuild'),
            silenceLimit: _silenceLimit,
            onError: (_, __) => throw StateError('app'),
          ),
        );
        final broken = FakeSocket()..failure = 'broken';

        await time.complete(() => room.restore([broken]));
        time.run(
          () => room
            ..accept(broken, 'id', 'room', null)
            ..message(broken, utf8.encode('{"type":1}'))
            ..closed(broken),
        );
        await time.flush();

        expect(room.isRestoring, isFalse);
        expect(room.connections, isEmpty);
      });
    });
  });
}

List<List<int>> _split(Message message, {int pieces = 2}) {
  final frame = utf8.encode(message.serialize());
  final size = (frame.length / pieces).ceil();
  return [
    for (var index = 0; index < pieces; index++)
      [
        ...Protocol.fragmentMarker,
        ...[0, 0, 0, 9],
        ...[0, 0, 0, index],
        ...[0, 0, 0, pieces],
        ...frame.skip(index * size).take(size),
      ],
  ];
}

class _Connection implements TransportConnection {
  @override
  Stream<List<int>> get incoming =>
      Stream.fromFuture(Completer<List<int>>().future);

  @override
  bool get isConnected => true;

  @override
  Future<void> send(List<int> data) async {}

  @override
  Future<void> close() async {}
}
