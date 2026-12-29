// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:test/test.dart';

import '../../../utils/fake_connection.dart';
import '../../../utils/original_fault.dart';
import '../../../utils/scripted_connector.dart';

/// The signaling host, driven through `acceptConnection` with raw frames.
void main() {
  group('SignalingHost', () {
    const room = 'room-1';

    late SignalingHost host;
    late List<ServerEvent> events;

    void startHost({
      SignalingAuthorize? authorize,
      int maxPayloadSize = SignalingProtocol.defaultMaxPayloadSize,
      int? maxBufferSize,
      int maxPeers = SignalingProtocol.defaultMaxPeers,
    }) {
      host = SignalingHost(
        maxPeers: maxPeers,
        authorize: authorize,
        maxPayloadSize: maxPayloadSize,
        maxBufferSize: maxBufferSize,
      );
      events = [];
      host.serverEvents.listen(events.add);
    }

    tearDown(() => host.dispose());

    List<Message> received(FakeTransportConnection connection) {
      return connection.sent.map(wireCodec.decode).nonNulls.toList();
    }

    Future<(FakeTransportConnection, SignalingSession)> connect([
      FakeTransportConnection? custom,
    ]) async {
      final connection = custom ?? FakeTransportConnection();
      final session = host.acceptConnection(connection)!;
      await pumpEventQueue();
      return (connection, session);
    }

    Future<void> deliver(
      FakeTransportConnection connection,
      Message message,
    ) async {
      connection.receive(wireCodec.encode(message)!);
      await pumpEventQueue();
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
      final target = PeerId.generate();
      final (other, _) = await join(target);
      other.sent.clear();

      await deliver(
        connection,
        SignalingSignalMessage(
          documentId: 'room-2',
          to: target,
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
          wireCodec.encode(
            SignalingJoinMessage(documentId: room, peerId: PeerId.generate()),
          )!,
        )
        ..receive(
          wireCodec.encode(
            SignalingJoinMessage(
              documentId: 'room-2',
              peerId: PeerId.generate(),
            ),
          )!,
        );
      await pumpEventQueue();
      await pumpEventQueue();

      expect(host.rooms, {room});
      expect(
        received(connection).whereType<ErrorMessage>().single.code,
        Protocol.errorInvalidMessage,
      );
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
      for (final fragment in fragments.take(2)) {
        connection.receive(fragment);
        await pumpEventQueue();
      }
      // About 2000 bytes: within the limit.
      expect(connection.sent, isEmpty);

      connection.receive(fragments.elementAt(2));
      await pumpEventQueue();
      expect(
        (received(connection).single as ErrorMessage).code,
        Protocol.errorMessageTooLarge,
      );
    });

    test('signals past what a stuck peer can hold are refused, the rest arrive',
        () async {
      startHost(maxBufferSize: 8 * 1024);
      final target = PeerId.generate();
      final gate = Completer<void>();
      final (sender, _) = await join(PeerId.generate());
      final (stuck, _) =
          await join(target, FakeTransportConnection()..gate = gate);

      Future<void> signal(int number) => deliver(
            sender,
            SignalingSignalMessage(
              documentId: room,
              to: target,
              payload: '$number'.padRight(1000),
            ),
          );
      List<String> arrived() => [
            for (final message
                in received(stuck).whereType<SignalingSignalMessage>())
              message.payload.trim(),
          ];

      for (var i = 0; i < 10; i++) {
        await signal(i);
      }

      expect(stuck.isClosed, isFalse);
      expect(host.peersIn(room), contains(target));
      // Half of the buffer holds three signals.
      expect(
        received(sender).whereType<ErrorMessage>().map((e) => e.code),
        List.filled(7, SignalingProtocol.errorPeerBusy),
      );

      gate.complete();
      await pumpEventQueue();
      expect(arrived(), ['0', '1', '2']);

      // It reads again: there is room for the next signal.
      await signal(10);
      expect(arrived(), ['0', '1', '2', '10']);
    });

    test('a signal that fills the whole budget of its target is accepted',
        () async {
      final target = PeerId.generate();
      final from = PeerId.generate();
      final signal = SignalingSignalMessage(
        documentId: room,
        to: target,
        payload: 'x' * 1000,
      );
      final forwarded = SignalingSignalMessage(
        documentId: room,
        to: target,
        from: from,
        payload: signal.payload,
      );
      // Half of the buffer forwards signals.
      startHost(maxBufferSize: 2 * wireCodec.encode(forwarded)!.length);
      final (sender, _) = await join(from);
      final gate = Completer<void>();
      final (stuck, _) =
          await join(target, FakeTransportConnection()..gate = gate);
      sender.sent.clear();

      await deliver(sender, signal);

      expect(sender.sent, isEmpty);
      gate.complete();
      await pumpEventQueue();
      expect(received(stuck).last, isA<SignalingSignalMessage>());
    });

    test('maxPeers or maxPayloadSize below 1 throws', () {
      expect(() => SignalingHost(maxPeers: 0), throwsArgumentError);
      expect(() => SignalingHost(maxPayloadSize: 0), throwsArgumentError);
      host = SignalingHost();
    });

    test('a maxPayloadSize of 1 forwards a payload of one character', () async {
      startHost(maxPayloadSize: 1);
      final target = PeerId.generate();
      final (sender, _) = await join(PeerId.generate());
      final (receiver, _) = await join(target);

      await deliver(
        sender,
        SignalingSignalMessage(documentId: room, to: target, payload: 'x'),
      );

      expect(received(receiver).last, isA<SignalingSignalMessage>());
    });

    test('a full room still takes the newer join of a member', () async {
      startHost(maxPeers: 1);
      final peerId = PeerId.generate();
      final (first, _) = await join(peerId);

      final (second, _) = await join(peerId);

      expect(received(second).single, isA<SignalingJoinedMessage>());
      expect(
        (received(first).last as ErrorMessage).code,
        SignalingProtocol.errorPeerReplaced,
      );
      expect(host.peersIn(room), {peerId});
    });

    test('a stop tells no leaving peer about the others', () async {
      startHost();
      await join(PeerId.generate());
      await join(PeerId.generate());

      await host.stop();
      await pumpEventQueue();

      expect(
        events.where((e) => e.type == ServerEventType.clientDisconnected),
        hasLength(2),
      );
      expect(events.where((e) => e.type == ServerEventType.error), isEmpty);
    });

    test('another protocol version is refused and closed, not authorized',
        () async {
      var authorized = 0;
      startHost(
        authorize: (_, __, ___) {
          authorized++;
          return true;
        },
      );
      final (connection, _) = await connect();

      await deliver(
        connection,
        SignalingJoinMessage(
          documentId: room,
          peerId: PeerId.generate(),
          protocolVersion: Protocol.protocolVersion + 1,
        ),
      );
      await pumpEventQueue();

      expect(
        (received(connection).single as ErrorMessage).code,
        Protocol.errorUnsupportedProtocolVersion,
      );
      expect(authorized, 0);
      expect(connection.isClosed, isTrue);
      expect(host.rooms, isEmpty);
    });

    test('an authorize that throws refuses the join, reported with its cause',
        () async {
      final fault = OriginalFault();
      startHost(authorize: (_, __, ___) => fault.raise());

      final (connection, _) = await join(PeerId.generate());
      await pumpEventQueue();

      expect(
        (received(connection).single as ErrorMessage).code,
        SignalingProtocol.errorJoinRefused,
      );
      expect(connection.isClosed, isTrue);
      expect(host.rooms, isEmpty);

      expect(
        events.where((e) => e.error != null),
        [fault.isCarried],
      );
    });

    test('a replaced peer that cannot be told leaves no unhandled error',
        () async {
      final fault = OriginalFault();
      startHost();
      final peerId = PeerId.generate();
      final (replaced, _) = await join(peerId);
      replaced.sendFault = fault;

      final (connection, _) = await join(peerId);
      await pumpEventQueue();

      expect(replaced.isClosed, isTrue);
      expect(received(connection).single, isA<SignalingJoinedMessage>());
      expect(
        events.where((e) => e.type == ServerEventType.error),
        [fault.isCarried],
      );
    });

    test('a replaced session that has not read it yet does not join again',
        () async {
      startHost();
      final peerId = PeerId.generate();
      final gate = Completer<void>();
      final (stuck, _) = await join(peerId);
      stuck.gate = gate;
      final (_, newer) = await join(peerId);

      await deliver(
        stuck,
        SignalingJoinMessage(documentId: room, peerId: peerId),
      );

      expect(newer.room, room);
      gate.complete();
      await pumpEventQueue();
      expect(stuck.isClosed, isTrue);
      expect(host.rooms, {room});
    });

    test('a session that closes while authorize runs never joins', () async {
      final gate = Completer<bool>();
      startHost(authorize: (_, __, ___) => gate.future);
      final (connection, _) = await join(PeerId.generate());

      await connection.peerCloses();
      await pumpEventQueue();
      gate.complete(true);
      await pumpEventQueue();

      expect(host.rooms, isEmpty);
      expect(connection.sent, isEmpty);
    });

    test('a host stopped while authorize runs never joins', () async {
      final gate = Completer<bool>();
      startHost(authorize: (_, __, ___) => gate.future);
      await join(PeerId.generate());

      // In the same turn: authorize returns before the host drops the session.
      gate.complete(true);
      final stopping = host.stop();
      await stopping;
      await pumpEventQueue();

      expect(
        events.where((e) => e.type == ServerEventType.clientHandshake),
        isEmpty,
      );
    });

    test('the room is gone once its last peer leaves', () async {
      startHost();
      final (connection, _) = await join(PeerId.generate());
      expect(host.rooms, {room});

      await connection.peerCloses();
      await pumpEventQueue();

      expect(host.rooms, isEmpty);
      expect(host.peersIn(room), isEmpty);
    });
  });
}
