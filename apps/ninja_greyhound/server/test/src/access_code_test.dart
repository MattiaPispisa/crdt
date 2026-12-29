// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:greyhound_worker/greyhound_worker.dart';
import 'package:ninja_greyhound_server/ninja_greyhound_server.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import 'utils/fake_socket.dart';

const _code = 'hippopotamus';
const _otherCode = 'rhinoceros';

PeerId _peer(int n) =>
    PeerId.parse('00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}');

/// Calls the room like `js/worker.mjs`: the first event restores it.
class _App {
  _App(this.time, {this.maxPeers = 8});

  final FakeTime time;
  final int maxPeers;
  final List<FakeSocket> sockets = [];
  final List<Object> errors = [];
  HibernatingRoom? _room;
  int _peers = 0;

  HibernatingRoom _create() => HibernatingRoom(
        createHost: (room) => SignalingHost(
          maxPeers: maxPeers,
          authorize: accessCodeCheck(room, Attempts()),
        ),
        openingType: SignalingMessageType.signalingJoin.value,
        rebuildOpening: rebuildJoinOpening,
        silenceLimit: const Duration(seconds: 150),
        savesAddress: true,
        onError: (error, _) => errors.add(error),
      );

  Future<void> _run(void Function(HibernatingRoom room) handle) async {
    var room = _room;
    if (room == null) {
      room = _room = time.run(_create);
      final open = [...sockets.where((socket) => !socket.isClosed)];
      await time.complete(() => _room!.restore(open));
    }
    time.run(() => handle(room!));
    await time.flush();
  }

  void hibernate() {
    _room = null;
    for (final socket in sockets) {
      socket.received.clear();
    }
  }

  Future<FakeSocket> connect({String? address}) async {
    final socket = FakeSocket();
    final sessionId = 'id-${sockets.length}';
    await _run((room) {
      sockets.add(socket);
      room.accept(socket, sessionId, 'room', address);
    });
    return socket;
  }

  Uint8List _frame(Message message) =>
      Uint8List.fromList(utf8.encode(message.serialize()));

  SignalingJoinMessage joinMessage(
    String? token, {
    PeerId? peerId,
    String room = 'room',
  }) =>
      SignalingJoinMessage(
        documentId: room,
        peerId: peerId ?? _peer(++_peers),
        token: token,
      );

  Future<void> send(FakeSocket socket, Message message) =>
      _run((room) => room.message(socket, _frame(message)));

  /// Both messages arrive before any of them is handled.
  Future<void> sendTogether(Map<FakeSocket, Message> messages) => _run((room) {
        for (final entry in messages.entries) {
          room.message(entry.key, _frame(entry.value));
        }
      });

  Future<FakeSocket> join(
    String? token, {
    String? address,
    PeerId? peerId,
    String room = 'room',
  }) async {
    final socket = await connect(address: address);
    await send(socket, joinMessage(token, peerId: peerId, room: room));
    return socket;
  }

  Future<void> disconnect(FakeSocket socket) {
    socket.isClosed = true;
    return _run((room) => room.closed(socket));
  }

  Future<void> wrongCodes(int times, {String? address}) async {
    for (var i = 0; i < times; i++) {
      final socket = await join(_otherCode, address: address);
      expect(socket.errorCodes, [SignalingProtocol.errorJoinRefused]);
    }
  }
}

void _expectRefused(
  FakeSocket socket, [
  String code = SignalingProtocol.errorJoinRefused,
]) {
  expect(socket.errorCodes, [code]);
  expect(socket.joined, isFalse);
  expect(socket.isClosed, isTrue);
  expect(socket.attachment, isNull);
}

void _test(String description, Future<void> Function(FakeTime time) body) =>
    test(description, () => fakeTime(body));

void main() {
  group('accessCodeCheck', () {
    _test('lets in who brings the code of the first peer', (time) async {
      final app = _App(time);
      final a = await app.join(_code);

      final b = await app.join(_code);

      expect(a.joined, isTrue);
      expect(b.of<SignalingJoinedMessage>().single.peers, [_peer(1)]);
      expect(app.errors, isEmpty);
    });

    _test('refuses another code, and the peers hear nothing', (time) async {
      final app = _App(time);
      final a = await app.join(_code);

      _expectRefused(await app.join(_otherCode));

      expect(a.of<SignalingPeerJoinedMessage>(), isEmpty);
    });

    for (final token in [null, '']) {
      _test('refuses the token ${jsonEncode(token)}', (time) async {
        final app = _App(time);

        _expectRefused(await app.join(token));

        expect((await app.join(_code)).joined, isTrue);
      });
    }

    _test('refuses another room, and takes no code from it', (time) async {
      final app = _App(time);

      _expectRefused(await app.join(_code, room: 'elsewhere'));

      expect((await app.join(_otherCode)).joined, isTrue);
    });

    _test('takes one of two first joins with two codes', (time) async {
      final app = _App(time);
      final a = await app.connect();
      final b = await app.connect();

      await app.sendTogether({
        a: app.joinMessage(_code),
        b: app.joinMessage(_otherCode),
      });

      expect(a.joined, isTrue);
      _expectRefused(b);
    });

    _test('takes another code once everybody left', (time) async {
      final app = _App(time);
      final a = await app.join(_code);
      final b = await app.join(_code);

      await app.disconnect(a);
      _expectRefused(await app.join(_otherCode));
      await app.disconnect(b);

      expect((await app.join(_otherCode)).joined, isTrue);
    });

    _test('takes another code once the peers went silent', (time) async {
      final app = _App(time);
      final a = await app.join(_code);
      await time.elapse(
        const Duration(seconds: 151),
        step: const Duration(seconds: 1),
      );

      final b = await app.join(_otherCode);

      expect(a.isClosed, isTrue);
      expect(b.joined, isTrue);
    });

    _test('keeps no code of a join refused for a full room', (time) async {
      final app = _App(time, maxPeers: 2);
      final a = await app.join(_code);
      final b = await app.join(_code);

      _expectRefused(
        await app.join(_code),
        SignalingProtocol.errorRoomFull,
      );
      await app.disconnect(a);
      await app.disconnect(b);

      expect((await app.join(_otherCode)).joined, isTrue);
    });

    _test('blocks only the address of ten wrong codes', (time) async {
      final app = _App(time, maxPeers: 20);
      await app.join(_code, address: 'b');
      await app.join(_code, address: 'a');
      // Refusals of another kind do not count.
      _expectRefused(await app.join(null, address: 'a'));
      _expectRefused(
        await app.join(_code, address: 'a', room: 'elsewhere'),
      );
      await app.wrongCodes(9, address: 'a');
      expect((await app.join(_code, address: 'a')).joined, isTrue);
      await app.wrongCodes(1, address: 'a');

      _expectRefused(await app.join(_code, address: 'a'));
      expect((await app.join(_code, address: 'b')).joined, isTrue);

      await time.elapse(
        const Duration(minutes: 1),
        step: const Duration(seconds: 1),
      );
      expect((await app.join(_code, address: 'a')).joined, isTrue);
    });

    _test('counts the connections without an address together', (time) async {
      final app = _App(time);
      await app.join(_code, address: 'b');

      await app.wrongCodes(10);

      _expectRefused(await app.join(_code));
      expect((await app.join(_code, address: 'b')).joined, isTrue);
    });

    _test('keeps the code through a restore', (time) async {
      final app = _App(time);
      final a = await app.join(_code);
      final b = await app.join(_code);
      app.hibernate();

      _expectRefused(await app.join(_otherCode));
      final c = await app.join(_code);

      expect(a.isClosed, isFalse);
      expect(b.isClosed, isFalse);
      expect(c.of<SignalingJoinedMessage>().single.peers, hasLength(2));
      expect(app.errors, isEmpty);
    });

    _test('never puts a token in an attachment', (time) async {
      final app = _App(time);
      final a = await app.join(_code);
      await app.join(_otherCode);
      app.hibernate();
      await app.join(_code);

      final saved = jsonDecode(a.attachment!) as Map<String, dynamic>;
      expect(
        saved['opening'],
        allOf(containsPair('type', 60), isNot(contains('token'))),
      );
      final written = app.sockets.expand((socket) => socket.written).join();
      expect(written, isNot(contains(_code)));
      expect(written, isNot(contains(_otherCode)));
    });

    _test('saves the SHA-256 hash of the code', (time) async {
      final app = _App(time);

      final a = await app.join('abc');

      final saved = jsonDecode(a.attachment!) as Map<String, dynamic>;
      expect(saved['data'], {
        'codeHash': 'ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0=',
      });
    });
  });
}
