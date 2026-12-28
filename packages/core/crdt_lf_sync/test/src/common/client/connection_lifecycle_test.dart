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

const _welcome = RelayWelcomeMessage(
  documentId: _documentId,
  sessionId: 'session-1',
  changes: [],
  seq: 0,
  logLength: 0,
  compact: false,
);

/// Answers the opening message, and nothing else.
void _accept(Message message, ScriptedConnection connection) {
  if (message is RelayHelloMessage) {
    connection.push(_welcome);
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

/// Answers the opening message of each connection whose number, counted from
/// one, passes [when], and leaves the others waiting.
void Function(Message, ScriptedConnection) _acceptOnly(
  bool Function(int opening) when,
) {
  var openings = 0;
  return (message, connection) {
    if (message is RelayHelloMessage && when(++openings)) {
      _accept(message, connection);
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
    int maxMessageSize = Protocol.maxMessageSize,
  })  : connector = ScriptedConnector(answer),
        dialedAt = [],
        faults = [],
        _faultEvents = StreamController<SyncFault>.broadcast(),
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
      reconnect: () async {
        await onReconnect?.call();
        return lifecycle.connect();
      },
      ping: () => send(_ping),
      onConnected: () => connects++,
      onDisconnected: () {},
      reconnectDelay: _reconnectDelay,
      maxReconnectAttempts: maxReconnectAttempts,
      pingInterval: _pingInterval,
      pingTimeout: _pingTimeout,
      maxBufferSize: Protocol.maxBufferSize,
      maxFrameSize: Protocol.maxFrameSize,
      maxMessageSize: maxMessageSize,
      reportFault: (fault) {
        faults.add(fault);
        _faultEvents.add(fault);
        lostAt.add(time.async.elapsed);
      },
      onConnectionLost: () => connectionLostAt.add(time.async.elapsed),
    );
    lifecycle.messages.listen((message) {
      if (message is RelayWelcomeMessage) {
        _handshake.succeed();
        if (import case final import?) {
          unawaited(
            lifecycle.importServedState(import, failureIsError: true),
          );
        }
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

  /// Runs in each reconnect, before its connect: it can wait, or throw.
  Future<void> Function()? onReconnect;

  /// Imports the state of each welcome, and tells whether it went in.
  bool Function()? import;

  /// The number of `onConnected` calls.
  int connects = 0;

  ConnectionStatus status = ConnectionStatus.disconnected;
  final List<ConnectionStatus> statuses;

  /// The time of each dial.
  final List<Duration> dialedAt;
  final List<SyncFault> faults;

  /// Tells of each fault as the stream of a real client: a microtask later.
  final StreamController<SyncFault> _faultEvents;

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

  /// The errors that nothing handles after a [connectGuarded].
  final List<Object> uncaught = [];

  /// Connects in a zone that keeps the errors of the reconnects that follow.
  Future<bool> connectGuarded() => time.complete(
        () => runZonedGuarded(
          lifecycle.connect,
          (error, _) => uncaught.add(error),
        )!,
      );

  Future<void> disconnect() => time.complete(lifecycle.disconnect);

  /// Closes the lifecycle as a client does in its own `dispose`.
  void dispose() {
    unawaited(lifecycle.disconnect());
    lifecycle.dispose();
  }

  /// Connects as a listener of the faults, on the one number [nth]. Returns
  /// the results.
  List<bool> connectOnFault(int nth) {
    final results = <bool>[];
    var count = 0;
    time.run(
      () => _faultEvents.stream.listen((_) {
        if (++count == nth) {
          unawaited(lifecycle.connect().then(results.add));
        }
      }),
    );
    return results;
  }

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
    int maxMessageSize = Protocol.maxMessageSize,
  }) =>
      fakeTime(
        (time) => body(
          time.run(
            () => _Client(
              time,
              answer: answer,
              maxReconnectAttempts: maxReconnectAttempts,
              maxMessageSize: maxMessageSize,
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

    test('a connection opened by hand and lost is replaced after one delay',
        () {
      return withClient(answer: _acceptAndPong, (client, time) async {
        expect(await client.connect(), isTrue);
        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.elapse(_pingInterval ~/ 2);
        expect(await client.connect(), isTrue);

        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.flush();
        expect(client.status, ConnectionStatus.reconnecting);
        await time.elapse(const Duration(seconds: 1));

        expect(
          client.dialedAt.map((at) => at.inMilliseconds),
          [0, 50, 150],
        );
        expect(client.status, ConnectionStatus.connected);
      });
    });

    test('a connection opened by hand ends the wait of the reconnect', () {
      return withClient(answer: _acceptAndPong, (client, time) async {
        expect(await client.connect(), isTrue);
        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.flush();
        client.import = () => false;
        expect(await client.connect(), isTrue);
        final opened = client.connector.lastOpened;

        await time.elapse(const Duration(minutes: 1));

        expect(client.dialedAt, [Duration.zero, Duration.zero]);
        expect(opened.isClosed, isFalse);
        expect(client.status, ConnectionStatus.error);
      });
    });

    test('closes the last connection after maxReconnectAttempts', () {
      return withClient(
        maxReconnectAttempts: 1,
        answer: (_, __) {},
        (client, time) async {
          expect(await client.connect(), isFalse);
          await time.elapse(const Duration(minutes: 1));

          expect(client.connector.opened, hasLength(2));
          expect(client.connector.lastOpened.isClosed, isTrue);
          expect(client.status, ConnectionStatus.error);
          expect(client.faults, hasLength(2));
          expect(time.async.pendingTimers, isEmpty);
        },
      );
    });

    test('that throws does not stop the reconnects that follow', () {
      return withClient((client, time) async {
        expect(await client.connectGuarded(), isTrue);
        final cause = StateError('reconnect');
        client.onReconnect = () => throw cause;
        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.elapse(_reconnectDelay(0));
        expect(client.uncaught, [same(cause)]);

        client.onReconnect = null;
        expect(await client.connectGuarded(), isTrue);
        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.elapse(_reconnectDelay(0));

        expect(client.dialedAt, hasLength(3));
        expect(client.status, ConnectionStatus.connected);
      });
    });

    test('that throws after a disconnect leaves the next loop alone', () {
      return withClient((client, time) async {
        expect(await client.connectGuarded(), isTrue);
        final old = Completer<void>();
        var reconnects = 0;
        client.onReconnect = () async {
          if (++reconnects == 1) {
            await old.future;
            throw StateError('reconnect');
          }
        };
        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.elapse(_reconnectDelay(0));
        await client.disconnect();
        expect(await client.connectGuarded(), isTrue);
        // The next loop waits for its delay.
        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.flush();

        old.complete();
        await time.flush();
        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.elapse(const Duration(seconds: 1));

        expect(client.uncaught, hasLength(1));
        expect(reconnects, 2);
      });
    });

    test('an opening reply too large ends a reconnect that waits', () {
      final reply =
          FrameFragmenter(maxFrameSize: 2048).split(List.filled(4096, 0));
      return withClient(
        maxMessageSize: 1024,
        answer: (_, connection) => connection.receive(reply.first),
        (client, time) async {
          client.onDial = unreachable;
          expect(await client.connect(), isFalse);
          expect(client.status, ConnectionStatus.reconnecting);

          client.onDial = null;
          expect(await client.connect(), isFalse);
          await time.elapse(const Duration(minutes: 1));

          expect(client.dialedAt, [Duration.zero, Duration.zero]);
          expect(client.status, ConnectionStatus.error);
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

    /// Calls connect twice in the same turn, after [before].
    Future<List<bool>> connectTwice(
      _Client client,
      FakeTime time, {
      void Function()? before,
    }) =>
        time.complete(() {
          before?.call();
          return Future.wait([
            client.lifecycle.connect(),
            client.lifecycle.connect(),
          ]);
        });

    test('two connects in the same turn share one connection', () {
      return withClient((client, time) async {
        expect(await connectTwice(client, time), [true, true]);

        expect(client.dialedAt, hasLength(1));
        expect(
          client.connector.lastOpened.sentMessages,
          [isA<RelayHelloMessage>()],
        );
        expect(client.connects, 1);
        expect(
          client.statuses,
          [ConnectionStatus.connecting, ConnectionStatus.connected],
        );
      });
    });

    test('two connects in the same turn share one failure', () {
      return withClient(maxReconnectAttempts: 2, (client, time) async {
        client.onDial = unreachable;

        expect(await connectTwice(client, time), [false, false]);
        expect(client.faults, hasLength(1));
        await time.elapse(const Duration(minutes: 1));

        expect(
          client.dialedAt.map((at) => at.inMilliseconds),
          [0, 100, 300],
        );
      });
    });

    test('two connects that wait for a disconnect share one connection', () {
      return withClient((client, time) async {
        expect(await client.connect(), isTrue);

        final connected = await connectTwice(
          client,
          time,
          before: () => unawaited(client.lifecycle.disconnect()),
        );

        expect(connected, [true, true]);
        expect(client.dialedAt, hasLength(2));
        expect(client.connects, 2);
      });
    });

    test('a disconnect ends two connects, and leaves the next one alone', () {
      return withClient(
        answer: _acceptOnly((opening) => opening > 1),
        (client, time) async {
          final connecting = time.run(
            () => Future.wait([
              client.lifecycle.connect(),
              client.lifecycle.connect(),
            ]),
          );
          await time.flush();
          expect(client.dialedAt, hasLength(1));

          final next = await time.complete(() {
            unawaited(client.lifecycle.disconnect());
            return client.lifecycle.connect();
          });

          expect(next, isTrue);
          expect(await time.complete(() => connecting), [false, false]);
          expect(client.dialedAt, [Duration.zero, Duration.zero]);
          expect(client.faults, isEmpty);
        },
      );
    });

    test('a connect during a reconnect that has not dialed shares it', () {
      return withClient((client, time) async {
        expect(await client.connect(), isTrue);
        // The reconnect stops while it closes the lost connection.
        final closing =
            client.connector.lastOpened.firstCloseGate = Completer<void>();
        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.elapse(_reconnectDelay(0));
        final connecting = time.run(client.lifecycle.connect);
        await time.flush();

        closing.complete();

        expect(await time.complete(() => connecting), isTrue);
        await time.elapse(_pingInterval);
        expect(client.dialedAt, [Duration.zero, _reconnectDelay(0)]);
        expect(client.connects, 2);
      });
    });

    test('on the fault of a failed attempt dials again', () {
      return withClient(maxReconnectAttempts: 0, (client, time) async {
        client.onDial =
            () async => client.dialedAt.length == 1 ? unreachable() : null;
        final results = client.connectOnFault(1);

        expect(await client.connect(), isFalse);
        await time.flush();

        expect(results, [true]);
        expect(client.dialedAt, hasLength(2));
        expect(client.status, ConnectionStatus.connected);
      });
    });

    /// Brings a client to an attempt that fails on the dial number `dials`,
    /// and tells of it with the fault of the same number.
    final failures = <String,
        ({
      int dials,
      Future<void> Function(_Client client, FakeTime time) fail,
    })>{
      'a failed connect': (
        dials: 1,
        fail: (client, time) async {
          expect(await client.connect(), isFalse);
        },
      ),
      'a failed reconnect': (
        dials: 2,
        fail: (client, time) async {
          expect(await client.connect(), isTrue);
          client.connector.lastOpened.receiveError(StateError('broken'));
          await time.elapse(_reconnectDelay(0));
        },
      ),
    };
    for (final MapEntry(key: name, value: (:dials, :fail))
        in failures.entries) {
      test('that replaces $name is the only attempt', () {
        return withClient(answer: _acceptAndPong, (client, time) async {
          final dial = Completer<void>();
          client.onDial = () async {
            if (client.dialedAt.length == dials) {
              return unreachable();
            }
            if (client.dialedAt.length > dials) {
              return dial.future;
            }
          };
          final results = client.connectOnFault(dials);
          await fail(client, time);
          await time.flush();
          // The timeout of the new handshake, and no reconnect.
          expect(time.async.pendingTimers, hasLength(1));
          client.statuses.clear();
          final failed = client.faults.length;

          final joining = time.run(client.lifecycle.connect);
          await time.elapse(const Duration(seconds: 1));
          expect(client.dialedAt, hasLength(dials + 1));
          expect(client.statuses, isEmpty);
          expect(client.status, ConnectionStatus.reconnecting);

          dial.complete();
          expect(await time.complete(() => joining), isTrue);
          expect(results, [true]);
          await time.elapse(const Duration(minutes: 1));

          expect(client.dialedAt, hasLength(dials + 1));
          expect(client.statuses, [ConnectionStatus.connected]);
          expect(client.faults, hasLength(failed));
        });
      });
    }

    for (final ended in [false, true]) {
      test('${ended ? 'after' : 'during'} a dispose does not dial', () {
        return withClient((client, time) async {
          expect(await client.connect(), isTrue);
          time.run(client.dispose);
          if (ended) {
            await time.flush();
          }

          expect(await client.connect(), isFalse);
          await time.elapse(const Duration(minutes: 1));

          expect(client.dialedAt, hasLength(1));
          expect(client.status, ConnectionStatus.disconnected);
          expect(time.async.pendingTimers, isEmpty);
        });
      });
    }

    test('opens a new connection after a disconnect during a handshake', () {
      return withClient(
        answer: _acceptOnly((opening) => opening > 1),
        (client, time) async {
          final first = time.run(client.lifecycle.connect);
          await time.flush();
          expect(client.dialedAt, hasLength(1));

          await client.disconnect();
          expect(await client.connect(), isTrue);
          expect(await time.complete(() => first), isFalse);

          // Nothing waited for the timeout of the first handshake.
          expect(client.dialedAt, [Duration.zero, Duration.zero]);
          expect(client.status, ConnectionStatus.connected);
          expect(client.connects, 1);
          expect(client.faults, isEmpty);
        },
      );
    });

    /// Brings a client to where each test disconnects it. `silence` stops the
    /// peer from answering.
    final states = <String,
        Future<void> Function(
      _Client client,
      FakeTime time,
      void Function() silence,
    )>{
      'an open connection': (client, time, silence) async {
        expect(await client.connect(), isTrue);
      },
      'a handshake': (client, time, silence) async {
        silence();
        time.run(() => unawaited(client.lifecycle.connect()));
        await time.flush();
      },
      'the handshake of a reconnect': (client, time, silence) async {
        expect(await client.connect(), isTrue);
        silence();
        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.elapse(_reconnectDelay(0));
        expect(client.dialedAt, hasLength(2));
      },
    };
    for (final MapEntry(key: name, value: reach) in states.entries) {
      test('right after a disconnect during $name opens a new connection', () {
        var answers = true;
        return withClient(
          maxReconnectAttempts: 1,
          answer: (message, connection) {
            if (answers) {
              _acceptAndPong(message, connection);
            }
          },
          (client, time) async {
            await reach(client, time, () => answers = false);
            answers = true;
            final old = client.connector.lastOpened;
            client.dialedAt.clear();
            client.faults.clear();
            client.statuses.clear();

            final connected = await time.complete(() {
              unawaited(client.lifecycle.disconnect());
              return client.lifecycle.connect();
            });
            expect(connected, isTrue);
            await time.elapse(const Duration(minutes: 1));

            expect(old.isClosed, isTrue);
            expect(client.connector.lastOpened.isClosed, isFalse);
            expect(client.dialedAt, hasLength(1));
            expect(client.statuses, [
              ConnectionStatus.disconnected,
              ConnectionStatus.connecting,
              ConnectionStatus.connected,
            ]);
            expect(client.faults, isEmpty);
          },
        );
      });
    }

    test('waits for every disconnect in progress', () {
      return withClient((client, time) async {
        expect(await client.connect(), isTrue);
        final closing =
            client.connector.lastOpened.firstCloseGate = Completer<void>();
        final connecting = time.run(() {
          unawaited(client.lifecycle.disconnect());
          unawaited(client.lifecycle.disconnect());
          return client.lifecycle.connect();
        });
        await time.flush();
        expect(client.dialedAt, hasLength(1));

        closing.complete();

        expect(await time.complete(() => connecting), isTrue);
        expect(client.dialedAt, hasLength(2));
        expect(client.status, ConnectionStatus.connected);
      });
    });

    test('hears nothing of a reconnect that ends after a disconnect', () {
      return withClient(
        answer: _acceptOnly((opening) => opening == 1),
        (client, time) async {
          expect(await client.connect(), isTrue);
          // The reconnect stops while it closes the lost connection.
          final closing =
              client.connector.lastOpened.firstCloseGate = Completer<void>();
          client.connector.lastOpened.receiveError(StateError('broken'));
          await time.elapse(_reconnectDelay(0));
          await client.disconnect();
          final connecting = time.run(client.lifecycle.connect);
          await time.flush();
          expect(client.dialedAt, hasLength(2));

          closing.complete();
          await time.elapse(_reconnectDelay(1));

          expect(client.status, ConnectionStatus.connecting);
          final joining = time.run(client.lifecycle.connect);
          await time.flush();
          client.connector.lastOpened.push(_welcome);
          expect(await time.complete(() => connecting), isTrue);
          expect(await time.complete(() => joining), isTrue);
          expect(client.dialedAt, hasLength(2));
        },
      );
    });

    test('that fails after a disconnect waits its own delays', () {
      return withClient((client, time) async {
        client.onDial = unreachable;
        expect(await client.connect(), isFalse);
        // The next attempt waits for 500 ms.
        await time.elapse(const Duration(seconds: 1));
        await client.disconnect();
        client.dialedAt.clear();
        final connectedAt = time.async.elapsed;

        expect(await client.connect(), isFalse);
        await time.elapse(const Duration(seconds: 1));

        expect(
          client.dialedAt.map((at) => (at - connectedAt).inMilliseconds),
          [0, 100, 300, 600, 1000],
        );
      });
    });
  });

  group('ConnectionLifecycle send', () {
    /// Connects, then leaves a send in flight, that ends as `sent`.
    Future<({Future<void> sent})> sendInFlight(
      _Client client,
      FakeTime time,
    ) async {
      expect(await client.connect(), isTrue);
      client.connector.lastOpened.gate = Completer<void>();
      final sent = time.run(() => client.send(_message(1)));
      await time.flush();
      return (sent: sent);
    }

    test('that ends as the connection is lost lets the reconnect run', () {
      return withClient(
        answer: _acceptAndPong,
        maxReconnectAttempts: 1,
        (client, time) async {
          final sending = await sendInFlight(client, time);

          client.connector.lastOpened
            ..gate!.complete()
            ..receiveError(StateError('broken'));
          await time.complete(() => sending.sent);
          expect(client.status, ConnectionStatus.reconnecting);
          await time.elapse(const Duration(minutes: 1));

          expect(client.dialedAt, [Duration.zero, _reconnectDelay(0)]);
          expect(client.statuses, [
            ConnectionStatus.connecting,
            ConnectionStatus.connected,
            ConnectionStatus.error,
            ConnectionStatus.reconnecting,
            ConnectionStatus.connected,
          ]);
        },
      );
    });

    test('that ends after a disconnect stays disconnected', () {
      return withClient((client, time) async {
        final sending = await sendInFlight(client, time);

        await client.disconnect();
        client.connector.lastOpened.gate!.complete();
        await time.complete(() => sending.sent);

        expect(client.status, ConnectionStatus.disconnected);
      });
    });

    test('that fails during a disconnect is no second loss', () {
      return withClient((client, time) async {
        final sending = await sendInFlight(client, time);
        final connection = client.connector.lastOpened;
        final closing = connection.firstCloseGate = Completer<void>();
        client.statuses.clear();
        time.run(() {
          unawaited(client.lifecycle.disconnect());
          unawaited(sending.sent.then<void>((_) {}, onError: (_) {}));
        });
        await time.flush();

        connection.gate!.completeError(StateError('broken'));
        await time.flush();
        closing.complete();
        await time.flush();

        expect(client.statuses, [ConnectionStatus.disconnected]);
        expect(client.connectionLostAt, hasLength(1));
        expect(client.faults, isEmpty);
      });
    });

    test('that ends on a replaced connection leaves the error of the next', () {
      return withClient(answer: _acceptAndPong, (client, time) async {
        final sending = await sendInFlight(client, time);
        final replaced = client.connector.lastOpened
          ..receiveError(StateError('broken'));
        await time.elapse(_reconnectDelay(0));
        expect(client.status, ConnectionStatus.connected);

        client._updateStatus(ConnectionStatus.error);
        replaced.gate!.complete();
        await time.complete(() => sending.sent);

        expect(client.status, ConnectionStatus.error);
      });
    });

    test('on a connection that ended opens no second one', () {
      return withClient(answer: _acceptAndPong, (client, time) async {
        expect(await client.connect(), isTrue);
        final ended = client.connector.lastOpened..isConnected = false;

        Object? failure;
        await time.complete(
          () => client.send(_message(1)).then<void>(
                (_) {},
                onError: (Object error) => failure = error,
              ),
        );
        time.run(() => unawaited(ended.peerCloses()));
        await time.elapse(const Duration(minutes: 1));

        for (final connection in client.connector.opened) {
          expect(connection.sentMessages.first, isA<RelayHelloMessage>());
        }
        expect(client.faults.single.kind, SyncFaultKind.connection);
        expect(client.dialedAt, [Duration.zero, _reconnectDelay(0)]);
        expect(client.status, ConnectionStatus.connected);
        expect(failure, isStateError);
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

    test('cancels a connect that waits for another disconnect', () {
      return withClient((client, time) async {
        expect(await client.connect(), isTrue);

        final connecting = time.run(() {
          unawaited(client.lifecycle.disconnect());
          return client.lifecycle.connect();
        });
        await client.disconnect();

        expect(await time.complete(() => connecting), isFalse);
        await time.elapse(const Duration(minutes: 1));
        expect(client.dialedAt, hasLength(1));
        expect(client.status, ConnectionStatus.disconnected);
        expect(time.async.pendingTimers, isEmpty);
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
