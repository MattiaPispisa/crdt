// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/signaling.dart';
import 'package:test/test.dart';

import '../../../utils/in_memory_transport.dart';

/// The client against a scripted host: each test writes the host's frames.
void main() {
  group('TransportSignalingClient', () {
    const room = 'room-1';

    final codec = JsonMessageCodec<Message>(
      toJson: (message) => message.toJson(),
      fromJson: (json) =>
          SignalingMessage.fromJson(json) ?? Message.fromJson(json),
    );

    late InMemoryConnector connector;
    late TransportSignalingClient client;
    late PeerId self;
    late List<TransportConnection> hostSides;

    setUp(() {
      hostSides = [];
      self = PeerId.generate();
      connector = InMemoryConnector(accept: hostSides.add);
      client = TransportSignalingClient(
        connector: connector,
        handshakeTimeout: const Duration(milliseconds: 200),
        reconnectBaseDelay: const Duration(milliseconds: 10),
        reconnectMaxDelay: const Duration(milliseconds: 10),
        reconnectJitter: Duration.zero,
      );
    });

    tearDown(() => client.close());

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    /// Starts a join; the host answers the join frame with [answer].
    Future<bool> joinAnswered(Message answer) async {
      final joining = client.join(room: room, peerId: self);
      await settle();
      final hostSide = hostSides.last;
      await hostSide.send(codec.encode(answer)!);
      return joining;
    }

    Future<void> hostSends(Message message) async {
      await hostSides.last.send(codec.encode(message)!);
      await settle();
    }

    test('a host of another protocol version makes it unsupported', () async {
      final joined = await joinAnswered(
        const SignalingJoinedMessage(
          documentId: room,
          peers: [],
          protocolVersion: Protocol.protocolVersion + 1,
        ),
      );

      expect(joined, isFalse);
      expect(client.connectionStatusValue, ConnectionStatus.unsupported);
      expect(
        client.refusal?.code,
        Protocol.errorUnsupportedProtocolVersion,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(connector.links, hasLength(1));
    });

    test('frames of another room, its own id or no sender are ignored',
        () async {
      final events = <SignalingPeerEvent>[];
      final payloads = <SignalingPayload>[];
      client.peerEvents.listen(events.add);
      client.payloads.listen(payloads.add);

      expect(
        await joinAnswered(
          SignalingJoinedMessage(documentId: room, peers: [self]),
        ),
        isTrue,
      );
      expect(client.peers, isEmpty, reason: 'its own id is no peer');

      final other = PeerId.generate();
      await hostSends(
        SignalingPeerJoinedMessage(documentId: 'room-2', peerId: other),
      );
      await hostSends(
        SignalingPeerJoinedMessage(documentId: room, peerId: self),
      );
      await hostSends(
        SignalingPeerLeftMessage(documentId: room, peerId: other),
      );
      await hostSends(
        SignalingSignalMessage(documentId: room, to: self, payload: 'x'),
      );

      expect(events, isEmpty);
      expect(payloads, isEmpty);
      expect(client.peers, isEmpty);
    });

    test('an error that refuses nothing only reaches errors', () async {
      final errors = <ErrorMessage>[];
      client.errors.listen(errors.add);
      await joinAnswered(
        const SignalingJoinedMessage(documentId: room, peers: []),
      );

      await hostSends(
        const ErrorMessage(
          documentId: '',
          code: Protocol.errorInvalidMessage,
          message: 'bad frame',
        ),
      );

      expect(errors.single.code, Protocol.errorInvalidMessage);
      expect(client.refusal, isNull);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
    });

    test('a join the host never answers retries on a new connection', () async {
      final joining = client.join(room: room, peerId: self);
      expect(await joining, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(connector.links.length, greaterThan(1));
      await hostSends(
        const SignalingJoinedMessage(documentId: room, peers: []),
      );
      expect(client.connectionStatusValue, ConnectionStatus.connected);
    });

    test('leave while joining resolves the join at once', () async {
      final joining = client.join(room: room, peerId: self);
      await settle();
      await client.leave();

      expect(await joining.timeout(const Duration(milliseconds: 100)), isFalse);
      expect(client.connectionStatusValue, ConnectionStatus.disconnected);
      expect(client.room, isNull);
    });

    test('join during a leave waits for it and stays in the room', () async {
      await joinAnswered(
        const SignalingJoinedMessage(documentId: room, peers: []),
      );

      final leaving = client.leave();
      final rejoining = client.join(room: room, peerId: self);
      await leaving;
      await settle();
      await hostSends(
        const SignalingJoinedMessage(documentId: room, peers: []),
      );

      expect(await rejoining, isTrue);
      expect(client.room, room);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
    });

    group('faults', () {
      late List<SyncFault> faults;

      setUp(() => faults = []);

      /// Joins with two retries, through a host that answers each join with
      /// [answer], then closes when [closes]; waits for every attempt.
      Future<InMemoryConnector> joinWithRetries({
        ErrorMessage? answer,
        bool closes = false,
        bool reachable = true,
      }) async {
        final connector = InMemoryConnector(
          accept: (hostSide) => hostSide.incoming.listen((_) async {
            if (answer != null) {
              await hostSide.send(codec.encode(answer)!);
            }
            if (closes) {
              await hostSide.close();
            }
          }),
        )..reachable = reachable;
        final client = TransportSignalingClient(
          connector: connector,
          handshakeTimeout: const Duration(milliseconds: 40),
          reconnectBaseDelay: const Duration(milliseconds: 5),
          reconnectMaxDelay: const Duration(milliseconds: 5),
          reconnectJitter: Duration.zero,
          maxReconnectAttempts: 2,
        );
        addTearDown(client.close);
        client.faults.listen(faults.add);

        expect(await client.join(room: room, peerId: self), isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return connector;
      }

      ErrorMessage error(String code) =>
          ErrorMessage(documentId: room, code: code, message: 'no');

      test('an unreachable host is one fault per attempt', () async {
        await joinWithRetries(reachable: false);

        expect(faults, hasLength(3));
        for (final fault in faults) {
          expect(fault.kind, SyncFaultKind.connection);
          expect(fault.error, isA<StateError>());
          expect(fault.stackTrace, isNotNull);
        }
      });

      for (final (code, closes, kind, attempts) in [
        (SignalingProtocol.errorRoomFull, true, SyncFaultKind.refusal, 3),
        (SignalingProtocol.errorRoomFull, false, SyncFaultKind.refusal, 3),
        (SignalingProtocol.errorJoinRefused, true, SyncFaultKind.refusal, 1),
        // Not a refusal: the join ends with its timeout, or with the close.
        (Protocol.errorInvalidMessage, true, SyncFaultKind.data, 3),
        (Protocol.errorInvalidMessage, false, SyncFaultKind.data, 3),
      ]) {
        test(
            '$code to a join is one fault per attempt, '
            '${closes ? 'then the host closes' : 'then nothing arrives'}',
            () async {
          final connector =
              await joinWithRetries(answer: error(code), closes: closes);

          expect(connector.links, hasLength(attempts));
          expect(faults, hasLength(attempts));
          for (final fault in faults) {
            expect(fault.kind, kind);
            expect((fault.error as ErrorMessage).code, code);
          }
        });
      }

      test('a host of another protocol version is one refusal', () async {
        client.faults.listen(faults.add);
        await joinAnswered(
          const SignalingJoinedMessage(
            documentId: room,
            peers: [],
            protocolVersion: Protocol.protocolVersion + 1,
          ),
        );
        await settle();

        expect(faults.single.kind, SyncFaultKind.refusal);
        expect(faults.single.error, same(client.refusal));
      });

      test('an error in the room is a fault of its kind, not a peer gone',
          () async {
        client.faults.listen(faults.add);
        await joinAnswered(
          const SignalingJoinedMessage(documentId: room, peers: []),
        );

        for (final code in [
          SignalingProtocol.errorPeerNotFound,
          Protocol.errorMessageTooLarge,
          Protocol.errorInvalidMessage,
          SignalingProtocol.errorPeerBusy,
          SignalingProtocol.errorPeerReplaced,
        ]) {
          await hostSends(error(code));
        }
        await settle();

        expect(
          faults
              .map((fault) => ((fault.error as ErrorMessage).code, fault.kind)),
          [
            (Protocol.errorMessageTooLarge, SyncFaultKind.data),
            (Protocol.errorInvalidMessage, SyncFaultKind.data),
            (SignalingProtocol.errorPeerBusy, SyncFaultKind.connection),
            (SignalingProtocol.errorPeerReplaced, SyncFaultKind.refusal),
          ],
        );
      });

      test('an error that arrives during leave is no fault', () async {
        client.faults.listen(faults.add);
        await joinAnswered(
          const SignalingJoinedMessage(documentId: room, peers: []),
        );

        unawaited(
          hostSides.last.send(
            codec.encode(error(SignalingProtocol.errorPeerBusy))!,
          ),
        );
        await client.leave();
        await settle();
        expect(faults, isEmpty);
      });

      test('close ends the stream', () async {
        final done = expectLater(client.faults, emitsDone);
        await client.close();
        await done;
      });
    });
  });
}
