// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:greyhound_worker/greyhound_worker.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import 'utils/fake_socket.dart';

RoomConnection _connection(
  FakeSocket socket, {
  bool Function()? isMuted,
  void Function()? onEnded,
}) =>
    RoomConnection(
      socket: socket,
      sessionId: 'session',
      room: 'room',
      isMuted: isMuted ?? () => false,
      onEnded: onEnded ?? () {},
    );

void main() {
  runTransportConnectionConformanceTests(
    name: 'RoomConnection',
    sendAfterOwnCloseFails: false,
    sendAfterPeerCloseFails: false,
    connect: () async {
      late final RoomConnection a;
      late final RoomConnection b;
      a = _connection(
        FakeSocket(onSend: (data) => b.receive(data), onClose: () => b.end()),
      );
      b = _connection(
        FakeSocket(onSend: (data) => a.receive(data), onClose: () => a.end()),
      );
      return (a, b);
    },
  );

  group('RoomConnection', () {
    late FakeSocket socket;

    setUp(() => socket = FakeSocket());

    test('sends nothing while muted, then sends again', () async {
      var muted = true;
      final connection = _connection(socket, isMuted: () => muted);

      await connection.send([1]);
      muted = false;
      await connection.send([2]);

      expect(socket.sent, [
        [2],
      ]);
    });

    test('closes the socket while muted', () async {
      final connection = _connection(socket, isMuted: () => true);

      await connection.close();

      expect(socket.closes, 1);
    });

    test('closes the socket only once', () async {
      final connection = _connection(socket);

      await connection.close();
      await connection.close();

      expect(socket.closes, 1);
    });

    test('clears the attachment when it ends, and tells it once', () async {
      var ended = 0;
      final connection = _connection(socket, onEnded: () => ended++)..save();
      expect(socket.attachment, isNotNull);

      connection
        ..end()
        ..save();
      await connection.close();

      expect(socket.attachment, isNull);
      expect(ended, 1);
      expect(socket.closes, 0);
    });

    test('ends also when the socket throws', () async {
      final connection = _connection(socket);
      socket.failure = 'gone';

      await connection.close();

      expect(connection.isConnected, isFalse);
    });

    test('reads back what it saved', () {
      RoomConnection(
        socket: socket,
        sessionId: 'session',
        room: 'room',
        address: '1.2.3.4',
        isMuted: () => false,
        onEnded: () {},
      )
        ..opening = {'type': 20, 'documentId': 'room'}
        ..presence = {'type': 100}
        ..putData('code', 'hash')
        ..save();

      final restored = RoomConnection.restored(
        socket: socket,
        attachment: socket.attachment!,
        isMuted: () => false,
        onEnded: () {},
      );

      expect(restored.sessionId, 'session');
      expect(restored.room, 'room');
      expect(restored.address, '1.2.3.4');
      expect(restored.opening, {'type': 20, 'documentId': 'room'});
      expect(restored.presence, {'type': 100});
      expect(restored.data, {'code': 'hash'});
      expect(
        restored.lastMessageAt.millisecondsSinceEpoch,
        socket.saved['at'],
      );
    });

    test('saves the data of the app at once', () {
      _connection(socket).putData('code', 'hash');

      expect(socket.saved['data'], {'code': 'hash'});
    });

    for (final (name, attachment) in [
      ('text that is not JSON', 'broken'),
      ('another JSON value', '[]'),
      ('a missing field', jsonEncode({'id': 'session'})),
      (
        'an opening that is not an object',
        jsonEncode({'id': 'a', 'room': 'b', 'at': 1, 'opening': 3}),
      ),
    ]) {
      test('does not read $name', () {
        expect(
          () => RoomConnection.restored(
            socket: socket,
            attachment: attachment,
            isMuted: () => false,
            onEnded: () {},
          ),
          throwsA(anything),
        );
      });
    }

    test('drops the presence when the attachment is too large', () {
      final connection = _connection(socket)
        ..opening = {'type': 20}
        ..presence = {'state': 'x' * FakeSocket.maxAttachment}
        ..save();

      expect(socket.saved['opening'], {'type': 20});
      expect(socket.saved.containsKey('presence'), isFalse);
      expect(connection.isConnected, isTrue);
    });

    test('closes when the attachment is too large without the presence', () {
      _connection(socket)
        ..opening = {'documentId': 'x' * FakeSocket.maxAttachment}
        ..presence = {'type': 100}
        ..save();

      expect(socket.closes, 1);
      expect(socket.attachment, isNull);
    });
  });
}
