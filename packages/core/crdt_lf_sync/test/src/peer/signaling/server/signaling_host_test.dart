// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:test/test.dart';

import '../../../utils/fake_connection.dart';
import '../../../utils/original_fault.dart';

/// A connection whose sends never complete: a peer that stopped reading.
class _StuckConnection extends FakeTransportConnection {
  @override
  Future<void> send(List<int> data) {
    sent.add(data);
    return Completer<void>().future;
  }
}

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

    void startHost({
      SignalingAuthorize? authorize,
      int maxPayloadSize = SignalingProtocol.defaultMaxPayloadSize,
      int? maxBufferSize,
    }) {
      host = SignalingHost(
        authorize: authorize,
        maxPayloadSize: maxPayloadSize,
        maxBufferSize: maxBufferSize,
      );
      events = [];
      host.serverEvents.listen(events.add);
    }

    tearDown(() => host.dispose());

    List<Message> received(FakeTransportConnection connection) {
      return connection.sent.map(codec.decode).nonNulls.toList();
    }

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    Future<(FakeTransportConnection, SignalingSession)> connect([
      FakeTransportConnection? custom,
    ]) async {
      final connection = custom ?? FakeTransportConnection();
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
      PeerId peerId, [
      FakeTransportConnection? custom,
    ]) async {
      final (connection, session) = await connect(custom);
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

    test('join frames back to back put the connection in one room', () async {
      startHost();
      // Delivers each frame at once: the second join arrives while the first
      // one waits.
      final (connection, _) =
          await connect(FakeTransportConnection(sync: true));

      connection
        ..receive(
          codec.encode(
            SignalingJoinMessage(documentId: room, peerId: PeerId.generate()),
          )!,
        )
        ..receive(
          codec.encode(
            SignalingJoinMessage(
              documentId: 'room-2',
              peerId: PeerId.generate(),
            ),
          )!,
        );
      await settle();
      await settle();

      expect(host.rooms, {room});
      expect(
        received(connection).whereType<ErrorMessage>().single.code,
        Protocol.errorInvalidMessage,
      );

      await connection.peerCloses();
      await settle();
      expect(host.rooms, isEmpty);
    });

    test('a payload over maxPayloadSize is refused to its sender', () async {
      startHost(maxPayloadSize: 16);
      final target = PeerId.generate();
      final (sender, _) = await join(PeerId.generate());
      final (receiver, _) = await join(target);
      receiver.sent.clear();

      await deliver(
        sender,
        SignalingSignalMessage(documentId: room, to: target, payload: 'x' * 17),
      );

      expect(
        (received(sender).last as ErrorMessage).code,
        Protocol.errorMessageTooLarge,
      );
      expect(receiver.sent, isEmpty);
      expect(sender.isClosed, isFalse);

      await deliver(
        sender,
        SignalingSignalMessage(documentId: room, to: target, payload: 'x' * 16),
      );
      expect(received(receiver).single, isA<SignalingSignalMessage>());
    });

    test('fragments past twice maxPayloadSize are refused', () async {
      startHost(maxPayloadSize: 1024);
      final (connection, _) = await connect();

      final fragments =
          FrameFragmenter(maxFrameSize: 1024).split(List.filled(4000, 0));
      for (final fragment in fragments.take(3)) {
        connection.receive(fragment);
        await settle();
      }

      expect(
        (received(connection).single as ErrorMessage).code,
        Protocol.errorMessageTooLarge,
      );
    });

    test('signals a peer does not read are refused, its session stays',
        () async {
      startHost(maxBufferSize: 8 * 1024);
      final target = PeerId.generate();
      final (sender, _) = await join(PeerId.generate());
      final (stuck, _) = await join(target, _StuckConnection());

      for (var i = 0; i < 10; i++) {
        await deliver(
          sender,
          SignalingSignalMessage(
            documentId: room,
            to: target,
            payload: 'x' * 1000,
          ),
        );
      }

      expect(stuck.isClosed, isFalse);
      expect(host.peersIn(room), contains(target));
      expect(
        received(sender).whereType<ErrorMessage>().map((e) => e.code),
        contains(SignalingProtocol.errorPeerBusy),
      );
    });

    test('a maxPayloadSize below 1 throws', () {
      expect(() => SignalingHost(maxPayloadSize: 0), throwsArgumentError);
      host = SignalingHost();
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

    test('an authorize that throws is reported with its cause', () async {
      final fault = OriginalFault();
      startHost(authorize: (_, __, ___) => fault.raise());

      await join(PeerId.generate());
      await settle();

      expect(
        events.where((e) => e.error != null),
        [fault.isCarried],
      );
    });

    test('an authorize that fails after dispose is silent', () async {
      final fault = OriginalFault();
      final gate = Completer<bool>();
      startHost(authorize: (_, __, ___) => gate.future);
      await join(PeerId.generate());

      await host.dispose();
      gate.completeError(fault.error, fault.stackTrace);
      await settle();

      expect(events.where((e) => e.error != null), isEmpty);
    });

    test('a replaced peer that cannot be told leaves no unhandled error',
        () async {
      final fault = OriginalFault();
      startHost();
      final peerId = PeerId.generate();
      final (replaced, _) = await join(peerId);
      replaced.sendFault = fault;

      final (connection, _) = await join(peerId);
      await settle();

      expect(replaced.isClosed, isTrue);
      expect(received(connection).single, isA<SignalingJoinedMessage>());
      expect(
        events.where((e) => e.type == ServerEventType.error),
        [fault.isCarried],
      );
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
