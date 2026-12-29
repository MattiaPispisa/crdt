// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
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

/// Records every call: the room must make none.
class _Storage implements KeyValueStorage {
  final List<String> calls = [];

  @override
  Object? get(String key) {
    calls.add('get');
    return null;
  }

  @override
  void put(String key, Object value) => calls.add('put');

  @override
  void delete(String key) => calls.add('delete');

  @override
  Map<String, Object> list({required String prefix, int? limit}) {
    calls.add('list');
    return {};
  }

  @override
  T transaction<T>(T Function() body) {
    calls.add('transaction');
    return body();
  }
}

/// Every send fails later, where nobody can catch it.
class _FailingSocket extends FakeSocket {
  int failures = 0;

  @override
  void send(Uint8List bytes) => scheduleMicrotask(() {
        failures += 1;
        throw StateError(_code);
      });
}

/// Calls the room like `js/worker.mjs`.
class _App {
  _App(this.time) {
    _create();
  }

  final FakeTime time;
  final _Storage storage = _Storage();
  final List<FakeSocket> sockets = [];

  /// What the room wrote, with `logError` or with `print`.
  final List<String> written = [];
  late WorkerRoom room;
  int _peers = 0;

  void _create() {
    room = time.run(
      () => runZoned(
        () => createSignalingRoom(storage, written.add),
        zoneSpecification: ZoneSpecification(
          print: (_, __, ___, line) => written.add(line),
        ),
      ),
    );
  }

  /// The object hibernates and wakes up with the open sockets.
  Future<void> wake() async {
    _create();
    final open = [...sockets.where((socket) => !socket.isClosed)];
    for (final socket in open) {
      socket.received.clear();
    }
    await time.complete(() => room.restore(open));
  }

  Future<void> _run(void Function() handle) async {
    time.run(handle);
    await time.flush();
  }

  Future<FakeSocket> connect({String? address, FakeSocket? as}) async {
    final socket = as ?? FakeSocket();
    final sessionId = 'id-${sockets.length}';
    sockets.add(socket);
    await _run(() => room.accept(socket, sessionId, 'room', address));
    return socket;
  }

  Future<void> send(FakeSocket socket, Message message) =>
      sendText(socket, message.serialize());

  Future<void> sendText(FakeSocket socket, String text) => _run(
        () => room.message(socket, Uint8List.fromList(utf8.encode(text))),
      );

  Future<FakeSocket> join(
    String token, {
    String? address,
    FakeSocket? as,
  }) async {
    final socket = await connect(address: address, as: as);
    await send(
      socket,
      SignalingJoinMessage(
        documentId: 'room',
        peerId: _peer(++_peers),
        token: token,
      ),
    );
    return socket;
  }

  Future<void> disconnect(FakeSocket socket) {
    socket.isClosed = true;
    return _run(() => room.closed(socket));
  }
}

void _test(String description, Future<void> Function(FakeTime time) body) =>
    test(description, () => fakeTime(body));

void main() {
  group('createSignalingRoom', () {
    _test('lets the peers with the code meet', (time) async {
      final app = _App(time);
      final a = await app.join(_code);

      final b = await app.join(_code);

      expect(b.of<SignalingJoinedMessage>().single.peers, [_peer(1)]);
      expect(a.of<SignalingPeerJoinedMessage>().single.peerId, _peer(2));
      final refused = await app.join(_otherCode);
      expect(refused.errorCodes, [SignalingProtocol.errorJoinRefused]);
    });

    _test('blocks the address of ten wrong codes', (time) async {
      final app = _App(time);
      await app.join(_code, address: 'b');
      for (var i = 0; i < 10; i++) {
        await app.join(_otherCode, address: 'a');
      }

      final blocked = await app.join(_code, address: 'a');
      final other = await app.join(_code, address: 'b');

      expect(blocked.joined, isFalse);
      expect(other.joined, isTrue);
    });

    _test('closes a socket silent for more than 150 seconds', (time) async {
      final app = _App(time);
      final a = await app.join(_code);
      await time.elapse(
        const Duration(seconds: 150),
        step: const Duration(seconds: 1),
      );
      await app.join(_code);
      expect(a.isClosed, isFalse);

      await time.elapse(
        const Duration(seconds: 1),
        step: const Duration(seconds: 1),
      );
      await app.join(_code);

      expect(a.isClosed, isTrue);
    });

    _test('tells a departure that is the first event after a restore',
        (time) async {
      final app = _App(time);
      final a = await app.join(_code);
      final b = await app.join(_code);
      await app.wake();
      expect(a.received, isEmpty);

      await app.disconnect(b);

      expect(a.of<SignalingPeerLeftMessage>().single.peerId, _peer(2));
    });

    _test('never touches the storage', (time) async {
      final app = _App(time);
      final a = await app.join(_code);
      final b = await app.join(_code);
      await app.wake();
      await app.join(_code);
      await app.disconnect(a);
      await app.disconnect(b);

      expect(app.storage.calls, isEmpty);
    });
  });

  group('createSignalingRoom log', () {
    _test('writes nothing for a broken frame', (time) async {
      final app = _App(time);
      final a = await app.join(_code);

      await app.sendText(a, '{"token": $_code');

      expect(a.errorCodes, [Protocol.errorInvalidMessage]);
      expect(app.written, isEmpty);
    });

    _test('writes nothing for an error nobody handles', (time) async {
      final app = _App(time);
      final socket = _FailingSocket();

      await app.join(_code, as: socket);

      expect(socket.failures, isPositive);
      expect(app.written, isEmpty);
    });

    _test('writes nothing for a failed restore', (time) async {
      final app = _App(time);
      final socket = FakeSocket()..attachment = '{$_code';
      app.sockets.add(socket);

      await app.wake();

      expect(socket.isClosed, isTrue);
      expect(app.written, isEmpty);
    });
  });
}
