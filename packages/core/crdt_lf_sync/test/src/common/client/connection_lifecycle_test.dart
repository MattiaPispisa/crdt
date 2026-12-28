// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/relay_client.dart';
import 'package:crdt_lf_sync/src/common/client/connection_lifecycle.dart';
import 'package:crdt_lf_sync/src/common/client/handshake_gate.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/common/liveness.dart';
import 'package:test/test.dart';

import '../../utils/fake_time.dart';
import '../../utils/scripted_connector.dart';

const _documentId = 'doc';
const _pingInterval = Duration(milliseconds: 100);
const _pingTimeout = Duration(seconds: 1);

/// The wait before each reconnect: 100 ms, 200 ms, 300 ms...
Duration _reconnectDelay(int attempts) =>
    Duration(milliseconds: 100 * (attempts + 1));

/// Answers the opening message, and nothing else.
void _accept(Message message, ScriptedConnection connection) {
  if (message is RelayHelloMessage) {
    connection.push(
      const RelayWelcomeMessage(
        documentId: _documentId,
        sessionId: 'session-1',
        changes: [],
        seq: 0,
        logLength: 0,
        compact: false,
      ),
    );
  }
}

/// Answers the opening message and the pings.
void _acceptAndPong(Message message, ScriptedConnection connection) {
  _accept(message, connection);
  if (message is PingMessage) {
    connection.push(
      Message.pong(
        documentId: _documentId,
        originalTimestamp: message.timestamp,
        responseTimestamp: message.timestamp,
      ),
    );
  }
}

/// Answers as [_acceptAndPong], then loses each connection whose number,
/// counted from one, passes [when] as soon as it has opened.
void Function(Message, ScriptedConnection) _loseAsItOpens(
  bool Function(int opening) when,
) {
  var openings = 0;
  return (message, connection) {
    _acceptAndPong(message, connection);
    if (message is RelayHelloMessage && when(++openings)) {
      connection.receiveError(StateError('broken'));
    }
  };
}

/// The least a client adds to a [ConnectionLifecycle].
///
/// An [ErrorMessage] refuses it for good.
class _Client {
  _Client(
    this.time, {
    void Function(Message, ScriptedConnection) answer = _accept,
    int? maxReconnectAttempts,
  })  : connector = ScriptedConnector(answer),
        dialedAt = [],
        faults = [],
        lostAt = [],
        connectionLostAt = [],
        statuses = [] {
    connector.onDial = () async {
      dialedAt.add(time.async.elapsed);
      await onDial?.call();
    };
    lifecycle = ConnectionLifecycle(
      name: 'client',
      handshake: _handshake,
      status: () => status,
      updateStatus: _updateStatus,
      isUnsupported: () => status.isUnsupported,
      transportFactory: () {
        onBuild?.call();
        return Transport.create(connector);
      },
      codec: CompressedCodec(wireCodec, compressor: NoCompression.instance),
      openingType: RelayMessageType.relayHello,
      open: () => _handshake.perform(
        send: () => lifecycle.send(
          RelayHelloMessage(
            documentId: _documentId,
            author: PeerId.generate(),
          ),
          attemptReconnect: false,
        ),
        timeout: Protocol.handshakeTimeout,
      ),
      reconnect: () => lifecycle.connect(),
      ping: () => send(_ping),
      onConnected: () => connects++,
      onDisconnected: () {},
      reconnectDelay: _reconnectDelay,
      maxReconnectAttempts: maxReconnectAttempts,
      pingInterval: _pingInterval,
      pingTimeout: _pingTimeout,
      maxBufferSize: Protocol.maxBufferSize,
      maxFrameSize: Protocol.maxFrameSize,
      maxMessageSize: Protocol.maxMessageSize,
      reportFault: (fault) {
        faults.add(fault);
        lostAt.add(time.async.elapsed);
      },
      onConnectionLost: () => connectionLostAt.add(time.async.elapsed),
    );
    lifecycle.messages.listen((message) {
      if (message is RelayWelcomeMessage) {
        _handshake.succeed();
      } else if (message is ErrorMessage) {
        _updateStatus(ConnectionStatus.unsupported);
        lifecycle.markLossExplained();
        _handshake.reset();
      }
    });
  }

  final FakeTime time;
  final ScriptedConnector connector;
  final HandshakeGate _handshake = HandshakeGate();
  late final ConnectionLifecycle lifecycle;

  /// Runs before each transport is built: it can throw.
  void Function()? onBuild;

  /// Runs in each dial: it can wait, or throw to fail the dial.
  Future<void> Function()? onDial;

  /// The number of `onConnected` calls.
  int connects = 0;

  ConnectionStatus status = ConnectionStatus.disconnected;
  final List<ConnectionStatus> statuses;

  /// The time of each dial.
  final List<Duration> dialedAt;
  final List<SyncFault> faults;

  /// The time of each fault.
  final List<Duration> lostAt;

  /// The time of each `onConnectionLost` call.
  final List<Duration> connectionLostAt;

  int get pings =>
      connector.lastOpened.sentMessages.whereType<PingMessage>().length;

  void _updateStatus(ConnectionStatus value) {
    if (value != status && !status.isUnsupported) {
      statuses.add(status = value);
    }
  }

  Future<bool> connect() => time.complete(lifecycle.connect);

  Future<void> disconnect() => time.complete(lifecycle.disconnect);

  Future<void> send(Message message) =>
      lifecycle.send(message, attemptReconnect: true);

  /// Sends a message of a bit more than [bytes].
  Future<void> upload(int bytes) => time.complete(() => send(_message(bytes)));
}

final _ping = Message.ping(documentId: _documentId, timestamp: 0);

Message _message(int bytes) => Message.error(
      documentId: _documentId,
      code: 'x',
      message: 'x' * bytes,
    );

void main() {
  /// Runs [body] on a client built in the fake zone.
  Future<void> withClient(
    Future<void> Function(_Client client, FakeTime time) body, {
    void Function(Message, ScriptedConnection) answer = _accept,
    int? maxReconnectAttempts,
  }) =>
      fakeTime(
        (time) => body(
          time.run(
            () => _Client(
              time,
              answer: answer,
              maxReconnectAttempts: maxReconnectAttempts,
            ),
          ),
          time,
        ),
      );

  Future<void> unreachable() => Future.error(StateError('unreachable'));

  group('ConnectionLifecycle ping', () {
    test('stays connected while the peer answers the pings', () {
      return withClient(answer: _acceptAndPong, (client, time) async {
        expect(await client.connect(), isTrue);

        await time.elapse(_pingTimeout * 3);

        expect(client.pings, 30);
        expect(
          client.statuses,
          [ConnectionStatus.connecting, ConnectionStatus.connected],
        );
        expect(client.faults, isEmpty);
        expect(client.connector.opened, hasLength(1));
      });
    });

    test('loses a silent peer after the timeout, then reconnects', () {
      return withClient((client, time) async {
        expect(await client.connect(), isTrue);

        // The first ping past the timeout finds the peer silent.
        final lostAt = _pingTimeout + _pingInterval;
        await time.elapse(lostAt);

        expect(client.lostAt, [lostAt]);
        expect(client.faults.single.kind, SyncFaultKind.connection);
        expect(client.faults.single.error, isA<TimeoutException>());
        expect(client.status, ConnectionStatus.reconnecting);

        await time.elapse(_reconnectDelay(0));

        expect(client.dialedAt, [Duration.zero, lostAt + _reconnectDelay(0)]);
        expect(client.status, ConnectionStatus.connected);
      });
    });

    final fragments =
        FrameFragmenter(maxFrameSize: 1024).split(List.filled(64 * 1024, 0));
    final frames = <String, List<int> Function(int index)>{
      'a fragment of an unfinished message': fragments.elementAt,
      'any message': (_) => wireCodec.encode(_ping)!,
    };
    for (final MapEntry(key: name, value: frameAt) in frames.entries) {
      test('$name is a sign of life', () {
        return withClient((client, time) async {
          expect(await client.connect(), isTrue);

          for (var i = 0; i < 30; i++) {
            client.connector.lastOpened.receive(frameAt(i));
            await time.elapse(_pingInterval);
          }

          expect(client.pings, 30);
          expect(client.faults, isEmpty);
          expect(client.connector.opened, hasLength(1));
        });
      });
    }

    final uploads = {
      'a large upload gets the time it needs': (
        bytes: Liveness.minUploadRate * 4,
        expiresAfter: _pingTimeout * 5,
      ),
      'a huge upload gets at most ten timeouts': (
        bytes: Liveness.minUploadRate * 15,
        expiresAfter: _pingTimeout * 10,
      ),
    };
    for (final MapEntry(key: name, value: upload) in uploads.entries) {
      test(name, () {
        return withClient((client, time) async {
          expect(await client.connect(), isTrue);
          await client.upload(upload.bytes);

          await time.elapse(_pingTimeout * 11);

          expect(
            client.lostAt.take(1),
            [upload.expiresAfter + _pingInterval],
          );
        });
      });
    }

    test('the time given to an upload ends with its connection', () {
      return withClient((client, time) async {
        expect(await client.connect(), isTrue);
        await client.upload(Liveness.minUploadRate * 15);

        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.elapse(_reconnectDelay(0));
        expect(client.status, ConnectionStatus.connected);

        await time.elapse(_pingTimeout * 2);

        expect(client.lostAt, [
          Duration.zero,
          _reconnectDelay(0) + _pingTimeout + _pingInterval,
        ]);
      });
    });

    test('disconnect stops the pings', () {
      return withClient((client, time) async {
        expect(await client.connect(), isTrue);
        expect(time.async.periodicTimerCount, 1);

        await client.disconnect();

        expect(time.async.pendingTimers, isEmpty);
        await time.elapse(_pingTimeout * 2);
        expect(client.status, ConnectionStatus.disconnected);
        expect(client.connector.opened, hasLength(1));
      });
    });
  });

  group('ConnectionLifecycle reconnect', () {
    test('retries a failed first connect until the peer is reachable', () {
      return withClient((client, time) async {
        client.onDial =
            () async => client.dialedAt.length < 8 ? unreachable() : null;

        expect(await client.connect(), isFalse);
        await time.elapse(const Duration(seconds: 3));

        // The waits grow by 100 ms each.
        expect(
          client.dialedAt.map((at) => at.inMilliseconds),
          [0, 100, 300, 600, 1000, 1500, 2100, 2800],
        );
        expect(client.faults, hasLength(7));
        expect(client.status, ConnectionStatus.connected);
      });
    });

    test('retries when the transport cannot be built', () {
      return withClient((client, time) async {
        final cause = StateError('no transport');
        client.onBuild = () => throw cause;
        expect(await client.connect(), isFalse);
        expect(client.faults.single.kind, SyncFaultKind.connection);
        expect(client.faults.single.error, same(cause));

        client.onBuild = null;
        await time.elapse(_reconnectDelay(0));

        expect(client.dialedAt, [_reconnectDelay(0)]);
        expect(client.status, ConnectionStatus.connected);
      });
    });

    test('a reconnect that succeeds starts the delays again', () {
      return withClient(answer: _acceptAndPong, (client, time) async {
        client.onDial =
            () async => client.dialedAt.length < 4 ? unreachable() : null;
        expect(await client.connect(), isFalse);
        await time.elapse(const Duration(seconds: 1));
        expect(client.status, ConnectionStatus.connected);

        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.elapse(const Duration(seconds: 1));

        expect(
          client.dialedAt.map((at) => at.inMilliseconds),
          [0, 100, 300, 600, 1100],
        );
      });
    });

    test('gives up after maxReconnectAttempts', () {
      return withClient(maxReconnectAttempts: 3, (client, time) async {
        client.onDial = unreachable;

        expect(await client.connect(), isFalse);
        await time.elapse(const Duration(minutes: 1));

        // The first connect, then three attempts.
        expect(
          client.dialedAt.map((at) => at.inMilliseconds),
          [0, 100, 300, 600],
        );
        expect(client.status, ConnectionStatus.error);
        expect(time.async.pendingTimers, isEmpty);
      });
    });

    /// Loses the connection to a peer that stays unreachable, for a minute.
    ///
    /// Returns when each dial that follows ran, in milliseconds from the loss.
    Future<List<int>> loseForGood(_Client client, FakeTime time) async {
      client
        ..onDial = unreachable
        ..dialedAt.clear();
      final lostAt = time.async.elapsed;
      client.connector.lastOpened.receiveError(StateError('broken'));
      await time.elapse(const Duration(minutes: 1));
      return [for (final at in client.dialedAt) (at - lostAt).inMilliseconds];
    }

    test('no ping runs between a loss and the next attempt', () {
      return withClient((client, time) async {
        expect(await client.connect(), isTrue);

        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.flush();

        expect(client.status, ConnectionStatus.reconnecting);
        expect(time.async.periodicTimerCount, 0);
      });
    });

    test('no timer is left once every attempt has failed', () {
      return withClient(maxReconnectAttempts: 5, (client, time) async {
        expect(await client.connect(), isTrue);

        await loseForGood(client, time);

        expect(client.status, ConnectionStatus.error);
        // The loss, then each of the five dials.
        expect(
          client.connectionLostAt.map((at) => at.inMilliseconds),
          [0, 100, 300, 600, 1000, 1500],
        );
        expect(time.async.pendingTimers, isEmpty);
      });
    });

    test('a connection lost as it opens gets no ping timer', () {
      return withClient(
        answer: _loseAsItOpens((_) => true),
        (client, time) async {
          await client.connect();

          // The next attempt is still waiting.
          expect(client.dialedAt, hasLength(1));
          expect(time.async.periodicTimerCount, 0);
        },
      );
    });

    test('a connect that succeeds past the limit gives back every attempt', () {
      return withClient(maxReconnectAttempts: 5, (client, time) async {
        expect(await client.connect(), isTrue);
        expect(await loseForGood(client, time), [100, 300, 600, 1000, 1500]);
        expect(client.status, ConnectionStatus.error);

        client.onDial = null;
        expect(await client.connect(), isTrue);

        expect(await loseForGood(client, time), [100, 300, 600, 1000, 1500]);
        expect(client.status, ConnectionStatus.error);
      });
    });

    test('a connect that fails past the limit dials only once', () {
      return withClient(maxReconnectAttempts: 5, (client, time) async {
        expect(await client.connect(), isTrue);
        await loseForGood(client, time);
        client.dialedAt.clear();

        expect(await client.connect(), isFalse);
        await time.elapse(const Duration(minutes: 1));

        expect(client.dialedAt, hasLength(1));
        expect(client.status, ConnectionStatus.error);
      });
    });

    test('a disconnect gives back every attempt', () {
      return withClient(maxReconnectAttempts: 5, (client, time) async {
        expect(await client.connect(), isTrue);
        await loseForGood(client, time);
        await client.disconnect();
        client.dialedAt.clear();
        final connectedAt = time.async.elapsed;

        expect(await client.connect(), isFalse);
        await time.elapse(const Duration(minutes: 1));

        expect(
          client.dialedAt.map((at) => (at - connectedAt).inMilliseconds),
          [0, 100, 300, 600, 1000, 1500],
        );
      });
    });

    test('messages queued on a broken transport never reach the next one', () {
      return withClient((client, time) async {
        expect(await client.connect(), isTrue);
        final broken = client.connector.lastOpened..gate = Completer<void>();
        time.run(() {
          for (var i = 0; i < 3; i++) {
            unawaited(
              client.send(_message(i)).then<void>((_) {}, onError: (_) {}),
            );
          }
        });
        await time.flush();
        expect(broken.sentMessages.whereType<ErrorMessage>(), hasLength(1));

        broken.receiveError(StateError('broken'));
        await time.elapse(_reconnectDelay(0));
        expect(client.status, ConnectionStatus.connected);
        broken.gate!.complete();
        await time.elapse(_pingInterval);

        final next = client.connector.lastOpened;
        expect(next, isNot(same(broken)));
        expect(client.pings, 1);
        expect(next.sentMessages.whereType<ErrorMessage>(), isEmpty);
        expect(client.faults, hasLength(1));
      });
    });

    test('a reconnect that is lost at once is tried again', () {
      return withClient(
        answer: _loseAsItOpens((opening) => opening == 2),
        (client, time) async {
          expect(await client.connect(), isTrue);
          client.connector.lastOpened.receiveError(StateError('broken'));

          await time.elapse(const Duration(seconds: 1));

          // The lost attempt is a failed one: the next waits longer.
          expect(
            client.dialedAt.map((at) => at.inMilliseconds),
            [0, 100, 300],
          );
          expect(client.status, ConnectionStatus.connected);
        },
      );
    });

    test('a connection lost as it opens is a failed connect', () {
      return withClient(
        maxReconnectAttempts: 0,
        answer: _loseAsItOpens((_) => true),
        (client, time) async {
          expect(await client.connect(), isFalse);
          await time.elapse(const Duration(minutes: 1));

          expect(
            client.statuses,
            [ConnectionStatus.connecting, ConnectionStatus.error],
          );
          expect(client.connects, 0);
          expect(client.faults, hasLength(1));
          expect(client.dialedAt, [Duration.zero]);
          expect(time.async.pendingTimers, isEmpty);
        },
      );
    });

    test('connections lost as they open count against the limit', () {
      return withClient(
        maxReconnectAttempts: 5,
        answer: _loseAsItOpens((_) => true),
        (client, time) async {
          expect(await client.connect(), isFalse);
          await time.elapse(const Duration(minutes: 1));

          expect(
            client.dialedAt.map((at) => at.inMilliseconds),
            [0, 100, 300, 600, 1000, 1500],
          );
          expect(client.statuses, isNot(contains(ConnectionStatus.connected)));
          expect(client.status, ConnectionStatus.error);
          expect(client.connects, 0);
          // One for each lost connection.
          expect(client.faults, hasLength(6));
          expect(time.async.pendingTimers, isEmpty);
        },
      );
    });

    test('connects after a first connection lost as it opens', () {
      return withClient(
        answer: _loseAsItOpens((opening) => opening == 1),
        (client, time) async {
          expect(await client.connect(), isFalse);
          expect(client.status, ConnectionStatus.reconnecting);

          await time.elapse(const Duration(seconds: 1));

          expect(
            client.dialedAt.map((at) => at.inMilliseconds),
            [0, 100],
          );
          expect(client.status, ConnectionStatus.connected);
          expect(client.connects, 1);
          expect(client.faults, hasLength(1));
        },
      );
    });

    test('a refusal ends the reconnects, and the connects that follow', () {
      return withClient(
        answer: (message, connection) => connection
          ..push(_message(1))
          ..receiveError(StateError('closed by the peer')),
        (client, time) async {
          expect(await client.connect(), isFalse);
          await time.elapse(const Duration(minutes: 1));
          expect(await client.connect(), isFalse);

          expect(client.dialedAt, [Duration.zero]);
          expect(client.status, ConnectionStatus.unsupported);
        },
      );
    });
  });

  group('ConnectionLifecycle connect', () {
    test('a connect during another one shares it', () {
      return withClient((client, time) async {
        final dial = Completer<void>();
        client.onDial = () => dial.future;
        final first = time.run(client.lifecycle.connect);
        await time.flush();
        final second = time.run(client.lifecycle.connect);
        await time.flush();

        dial.complete();

        expect(await time.complete(() => first), isTrue);
        expect(await time.complete(() => second), isTrue);
        expect(client.dialedAt, hasLength(1));
        expect(client.connects, 1);
      });
    });
  });

  group('ConnectionLifecycle disconnect', () {
    test('stops the retries of a failed first connect', () {
      return withClient((client, time) async {
        client.onDial = unreachable;

        expect(await client.connect(), isFalse);
        await client.disconnect();
        await time.elapse(const Duration(minutes: 1));

        expect(client.dialedAt, [Duration.zero]);
        expect(client.status, ConnectionStatus.disconnected);
      });
    });

    test('cancels a connect that has not dialed', () {
      return withClient((client, time) async {
        final connecting = time.run(client.lifecycle.connect);
        await client.disconnect();

        expect(await time.complete(() => connecting), isFalse);
        expect(client.dialedAt, isEmpty);
        expect(client.status, ConnectionStatus.disconnected);
      });
    });

    for (final reachable in [true, false]) {
      test(
          'cancels a dial that then '
          '${reachable ? 'succeeds' : 'fails'}, with no fault', () {
        return withClient((client, time) async {
          final dial = Completer<void>();
          client.onDial = () => dial.future;
          final connecting = time.run(client.lifecycle.connect);
          await time.flush();
          expect(client.dialedAt, hasLength(1));

          await client.disconnect();
          reachable ? dial.complete() : dial.completeError(StateError('down'));

          expect(await time.complete(() => connecting), isFalse);
          await time.elapse(const Duration(minutes: 1));
          for (final connection in client.connector.opened) {
            expect(connection.isClosed, isTrue);
            expect(connection.sent, isEmpty);
          }
          expect(client.dialedAt, hasLength(1));
          expect(client.faults, isEmpty);
          expect(client.status, ConnectionStatus.disconnected);
        });
      });
    }
  });
}
