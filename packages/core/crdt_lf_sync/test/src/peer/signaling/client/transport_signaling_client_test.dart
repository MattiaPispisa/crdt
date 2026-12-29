// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/signaling.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../../utils/in_memory_transport.dart';
import '../../../utils/scripted_connector.dart';

/// Lets pass more than a hundred times the longest reconnect delay, and many
/// handshake timeouts.
Future<void> _elapsePastReconnects() =>
    Future<void>.delayed(const Duration(seconds: 5));

/// The client against a scripted host: each test writes the host's frames.
void main() {
  group('TransportSignalingClient', () {
    const room = 'room-1';

    late InMemoryConnector connector;
    late TransportSignalingClient client;
    late PeerId self;
    late List<TransportConnection> hostSides;
    late List<SyncFault> faults;

    /// One event for each frame the host gets.
    late StreamController<void> frames;

    /// A test in fake time, on a new [client].
    void clientTest(String description, Future<void> Function() body) {
      test(description, () {
        return inFakeTime(() async {
          hostSides = [];
          faults = [];
          frames = StreamController<void>.broadcast();
          self = PeerId.generate();
          connector = InMemoryConnector(
            accept: (hostSide) {
              hostSides.add(hostSide);
              hostSide.incoming.listen((_) => frames.add(null));
            },
          );
          client = TransportSignalingClient(
            connector: connector,
            handshakeTimeout: const Duration(milliseconds: 200),
            reconnectBaseDelay: const Duration(milliseconds: 10),
            reconnectMaxDelay: const Duration(milliseconds: 10),
            reconnectJitter: Duration.zero,
          );
          client.faults.listen(faults.add);

          await body();

          await client.close();
        });
      });
    }

    /// Starts a join; the host answers the join frame with [answer].
    Future<bool> joinAnswered(Message answer) async {
      final joinArrives = frames.stream.first;
      final joining = client.join(room: room, peerId: self);
      await joinArrives;
      final hostSide = hostSides.last;
      await hostSide.send(wireCodec.encode(answer)!);
      return joining;
    }

    Future<void> hostSends(Message message) async {
      await hostSides.last.send(wireCodec.encode(message)!);
      await pumpEventQueue();
    }

    clientTest('a host of another protocol version makes it unsupported',
        () async {
      final joined = await joinAnswered(
        const SignalingJoinedMessage(
          documentId: room,
          peers: [],
          protocolVersion: Protocol.protocolVersion + 1,
        ),
      );

      expect(joined, isFalse);
      expect(
        client.refusal?.code,
        Protocol.errorUnsupportedProtocolVersion,
      );

      // Terminal: the connection is closed, one fault, and no other one.
      await pumpEventQueue();
      expect(connector.lastLink.remote.isConnected, isFalse);
      await _elapsePastReconnects();
      expect(client.connectionStatusValue, ConnectionStatus.unsupported);
      expect(connector.links, hasLength(1));
      expect(faults.single.kind, SyncFaultKind.refusal);
      expect(faults.single.error, same(client.refusal));
    });

    clientTest('frames of another room, its own id or no sender are ignored',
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
      // Read after the others, so they are all handled once these are.
      final joined = client.peerEvents.first;
      final signal = client.payloads.first;
      await hostSends(
        SignalingPeerJoinedMessage(documentId: room, peerId: other),
      );
      await hostSends(
        SignalingSignalMessage(
          documentId: room,
          to: self,
          from: other,
          payload: 'y',
        ),
      );
      await Future.wait([joined, signal]);

      expect(events, [SignalingPeerEvent.joined(other)]);
      expect(payloads.map((payload) => payload.payload), ['y']);
    });

    clientTest('the status is told once for each change', () async {
      final statuses = <ConnectionStatus>[];
      client.connectionStatus.listen(statuses.add);
      await joinAnswered(
        const SignalingJoinedMessage(documentId: room, peers: []),
      );

      // Each send that goes through reports the connection as up.
      await client.send(PeerId.generate(), 'x');
      await client.send(PeerId.generate(), 'x');
      await pumpEventQueue();

      expect(statuses, [
        ConnectionStatus.connecting,
        ConnectionStatus.connected,
      ]);
    });

    clientTest('leave after a terminal refusal is disconnected', () async {
      await joinAnswered(
        const ErrorMessage(
          documentId: room,
          code: SignalingProtocol.errorJoinRefused,
          message: 'no',
        ),
      );
      expect(client.connectionStatusValue, ConnectionStatus.error);

      await client.leave();

      expect(client.connectionStatusValue, ConnectionStatus.disconnected);
      expect(client.room, isNull);
      expect(client.peerId, isNull);
    });

    clientTest('a refusal ends the join before its timeout', () async {
      final joining = joinAnswered(
        const ErrorMessage(
          documentId: room,
          code: SignalingProtocol.errorRoomFull,
          message: 'full',
        ),
      );

      // The handshake timeout is 200 ms.
      expect(
        await joining.timeout(const Duration(milliseconds: 100)),
        isFalse,
      );
    });

    clientTest('a join the host never answers retries on a new connection',
        () async {
      final joining = client.join(room: room, peerId: self);
      expect(await joining, isFalse);

      expect(connector.links, hasLength(1));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(connector.links, hasLength(2));
      await hostSends(
        const SignalingJoinedMessage(documentId: room, peers: []),
      );
      expect(client.connectionStatusValue, ConnectionStatus.connected);
    });

    clientTest('a host that stops answering is left, and the room joined again',
        () async {
      final other = PeerId.generate();
      final silent = ScriptedConnector((message, connection) {
        if (message is SignalingJoinMessage) {
          connection.push(
            SignalingJoinedMessage(documentId: room, peers: [other]),
          );
        }
      });
      final client = TransportSignalingClient(
        connector: silent,
        token: 'secret',
        pingInterval: const Duration(milliseconds: 100),
        pingTimeout: const Duration(seconds: 1),
        reconnectBaseDelay: const Duration(milliseconds: 10),
        reconnectJitter: Duration.zero,
      );
      final events = <SignalingPeerEvent>[];
      client.peerEvents.listen(events.add);
      client.faults.listen(faults.add);
      expect(await client.join(room: room, peerId: self), isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 1050));
      expect(silent.opened, hasLength(1));
      expect(faults, isEmpty);
      final pings = silent.lastOpened.sentMessages.whereType<PingMessage>();
      expect(pings.map((ping) => ping.documentId).toSet(), {room});

      // The next ping finds the host silent for more than the timeout.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(faults.single.kind, SyncFaultKind.connection);
      expect(faults.single.error, isA<TimeoutException>());
      expect(silent.opened, hasLength(2));
      final rejoin =
          silent.lastOpened.sentMessages.single as SignalingJoinMessage;
      expect(
        (rejoin.documentId, rejoin.peerId, rejoin.token),
        (room, self, 'secret'),
      );
      expect(client.connectionStatusValue, ConnectionStatus.connected);
      expect(events, [SignalingPeerEvent.joined(other)]);
      await client.close();
    });

    clientTest('leave while joining resolves the join at once', () async {
      final joining = client.join(room: room, peerId: self);
      await pumpEventQueue();
      await client.leave();

      expect(await joining.timeout(const Duration(milliseconds: 100)), isFalse);
      expect(client.connectionStatusValue, ConnectionStatus.disconnected);
      expect(client.room, isNull);
    });

    clientTest('join during a leave waits for it and stays in the room',
        () async {
      await joinAnswered(
        const SignalingJoinedMessage(documentId: room, peers: []),
      );

      final joinArrives = frames.stream.first;
      final leaving = client.leave();
      final rejoining = client.join(room: room, peerId: self);
      await leaving;
      await joinArrives;
      await hostSends(
        const SignalingJoinedMessage(documentId: room, peers: []),
      );

      expect(await rejoining, isTrue);
      expect(client.room, room);
      expect(client.connectionStatusValue, ConnectionStatus.connected);
    });

    for (final (name, lastCall) in [
      ('leave', () => client.leave()),
      ('close', () => client.close()),
    ]) {
      clientTest('a $name after a join that waits for a leave wins', () async {
        await joinAnswered(
          const SignalingJoinedMessage(documentId: room, peers: []),
        );

        final leaving = client.leave();
        final rejoining = client.join(room: room, peerId: self);
        final last = lastCall();
        await Future.wait([leaving, last]);
        await Future<void>.delayed(const Duration(seconds: 20));

        expect(hostSides, hasLength(1));
        expect(await rejoining, isFalse);
        expect(client.room, isNull);
        expect(client.connectionStatusValue, ConnectionStatus.disconnected);
      });
    }

    group('faults', () {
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
              await hostSide.send(wireCodec.encode(answer)!);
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
        client.faults.listen(faults.add);

        expect(await client.join(room: room, peerId: self), isFalse);
        await _elapsePastReconnects();
        await client.close();
        return connector;
      }

      ErrorMessage error(String code) =>
          ErrorMessage(documentId: room, code: code, message: 'no');

      clientTest('an unreachable host is one fault per attempt', () async {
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
        clientTest(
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

      clientTest('an error in the room is a fault of its kind, not a peer gone',
          () async {
        final errors = <ErrorMessage>[];
        client.errors.listen(errors.add);
        await joinAnswered(
          const SignalingJoinedMessage(documentId: room, peers: []),
        );

        final sent = [
          error(SignalingProtocol.errorPeerNotFound),
          error(Protocol.errorMessageTooLarge),
          // The answer to a frame the host could not read names no room.
          const ErrorMessage(
            documentId: '',
            code: Protocol.errorInvalidMessage,
            message: 'bad frame',
          ),
          error(SignalingProtocol.errorPeerBusy),
        ];
        for (final message in sent) {
          await hostSends(message);
        }

        // None of them ends the stay in the room.
        expect(client.refusal, isNull);
        expect(client.connectionStatusValue, ConnectionStatus.connected);

        await hostSends(error(SignalingProtocol.errorPeerReplaced));

        expect(client.refusal?.code, SignalingProtocol.errorPeerReplaced);
        expect(errors.map((error) => error.code), [
          ...sent.map((error) => error.code),
          SignalingProtocol.errorPeerReplaced,
        ]);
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

      clientTest('an error left for after a leave is no fault', () async {
        final errors = <ErrorMessage>[];
        client.errors.listen(errors.add);
        final seen = <(int, int)>[];

        // No event tells that a frame is queued in the client: leave one turn
        // later each time, until the error is read with the leave started.
        for (var turns = 0; turns < 10; turns++) {
          errors.clear();
          faults.clear();
          await joinAnswered(
            const SignalingJoinedMessage(documentId: room, peers: []),
          );
          unawaited(
            hostSides.last.send(
              wireCodec.encode(error(SignalingProtocol.errorPeerBusy))!,
            ),
          );
          for (var i = 0; i < turns; i++) {
            await Future<void>.microtask(() {});
          }
          await client.leave();
          await pumpEventQueue();
          seen.add((errors.length, faults.length));
        }

        expect(seen, contains((1, 0)));
      });

      clientTest('a connection lost after an error in the room is a fault too',
          () async {
        await joinAnswered(
          const SignalingJoinedMessage(documentId: room, peers: []),
        );
        await hostSends(error(SignalingProtocol.errorPeerBusy));
        final lost = client.faults.first;

        await connector.lastLink.drop();

        // Before the next join can time out, after 200 ms.
        final fault = await lost.timeout(const Duration(milliseconds: 100));
        expect(fault.kind, SyncFaultKind.connection);
      });

      clientTest('close ends the stream', () async {
        final done = expectLater(client.faults, emitsDone);
        await client.close();
        await done;
      });
    });
  });
}
