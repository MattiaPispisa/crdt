// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:test/test.dart';

import '../../utils/fake_connection.dart';

/// The signaling host, driven through `acceptConnection` with raw frames.
void main() {
  group('SignalingHost', () {
    const room = 'room-1';

    final codec = JsonMessageCodec<Message>(
      toJson: (message) => message.toJson(),
      fromJson: (json) =>
          SignalingMessage.fromJson(json) ?? Message.fromJson(json),
    );

    late SignalingHost host;
    late List<ServerEvent> events;

    void startHost({SignalingAuthorize? authorize}) {
      host = SignalingHost(authorize: authorize);
      events = [];
      host.serverEvents.listen(events.add);
    }

    tearDown(() => host.dispose());

    List<Message> received(FakeTransportConnection connection) {
      return connection.sent.map(codec.decode).nonNulls.toList();
    }

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    Future<(FakeTransportConnection, SignalingSession)> connect() async {
      final connection = FakeTransportConnection();
      final session = host.acceptConnection(connection)!;
      await settle();
      return (connection, session);
    }

    Future<void> deliver(
      FakeTransportConnection connection,
      Message message,
    ) async {
      connection.receive(codec.encode(message)!);
      await settle();
    }

    Future<(FakeTransportConnection, SignalingSession)> join(
      PeerId peerId,
    ) async {
      final (connection, session) = await connect();
      await deliver(
        connection,
        SignalingJoinMessage(documentId: room, peerId: peerId),
      );
      return (connection, session);
    }

    test('a join sets the session room and reports a handshake', () async {
      startHost();
      final peerId = PeerId.generate();
      final (connection, session) = await join(peerId);

      expect(session.room, room);
      expect(session.peerId, peerId);
      expect(received(connection).single, isA<SignalingJoinedMessage>());
      final handshake = events.singleWhere(
        (e) => e.type == ServerEventType.clientHandshake,
      );
      expect(handshake.data?['peerId'], peerId.toString());
      expect(handshake.data?['documentId'], room);
    });

    test('a signal before a join is answered INVALID_MESSAGE', () async {
      startHost();
      final (connection, _) = await connect();

      await deliver(
        connection,
        SignalingSignalMessage(
          documentId: room,
          to: PeerId.generate(),
          payload: 'x',
        ),
      );

      final error = received(connection).single as ErrorMessage;
      expect(error.code, Protocol.errorInvalidMessage);
      expect(connection.isClosed, isFalse);
    });

    test('a signal for another room is answered INVALID_MESSAGE', () async {
      startHost();
      final (connection, _) = await join(PeerId.generate());
      final (other, _) = await join(PeerId.generate());
      other.sent.clear();

      await deliver(
        connection,
        SignalingSignalMessage(
          documentId: 'room-2',
          to: PeerId.generate(),
          payload: 'x',
        ),
      );

      expect(
        (received(connection).last as ErrorMessage).code,
        Protocol.errorInvalidMessage,
      );
      expect(other.sent, isEmpty);
    });

    test('a second join on one connection is answered, the first holds',
        () async {
      startHost();
      final peerId = PeerId.generate();
      final (connection, session) = await join(peerId);

      await deliver(
        connection,
        SignalingJoinMessage(documentId: 'room-2', peerId: PeerId.generate()),
      );

      expect(
        (received(connection).last as ErrorMessage).code,
        Protocol.errorInvalidMessage,
      );
      expect(session.room, room);
      expect(host.peersIn(room), {peerId});
      expect(host.rooms, {room});
    });

    test('another protocol version is refused and closed', () async {
      startHost();
      final (connection, _) = await connect();

      await deliver(
        connection,
        SignalingJoinMessage(
          documentId: room,
          peerId: PeerId.generate(),
          protocolVersion: Protocol.protocolVersion + 1,
        ),
      );
      await settle();

      expect(
        (received(connection).single as ErrorMessage).code,
        Protocol.errorUnsupportedProtocolVersion,
      );
      expect(connection.isClosed, isTrue);
      expect(host.rooms, isEmpty);
    });

    test('a session that closes while authorize runs never joins', () async {
      final gate = Completer<bool>();
      startHost(authorize: (_, __, ___) => gate.future);
      final (connection, _) = await join(PeerId.generate());

      await connection.peerCloses();
      await settle();
      gate.complete(true);
      await settle();

      expect(host.rooms, isEmpty);
      expect(connection.sent, isEmpty);
    });

    test('a host stopped while authorize runs never joins', () async {
      final gate = Completer<bool>();
      startHost(authorize: (_, __, ___) => gate.future);
      final (connection, _) = await join(PeerId.generate());

      await host.stop();
      gate.complete(true);
      await settle();

      expect(host.rooms, isEmpty);
      expect(received(connection), isEmpty);
    });

    test('the room is gone once its last peer leaves', () async {
      startHost();
      final (connection, _) = await join(PeerId.generate());
      expect(host.rooms, {room});

      await connection.peerCloses();
      await settle();

      expect(host.rooms, isEmpty);
      expect(host.peersIn(room), isEmpty);
    });
  });
}
