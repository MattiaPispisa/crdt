// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/relay_client.dart';
import 'package:crdt_lf_sync/src/common/client/client_strings.dart';
import 'package:crdt_lf_sync/src/common/client/connection_lifecycle.dart';
import 'package:crdt_lf_sync/src/common/client/handshake_gate.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/common/liveness.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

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

/// The first fragment of a message over [_smallMaxMessageSize].
final _oversized =
    FrameFragmenter(maxFrameSize: 2048).split(List.filled(4096, 0)).first;
const _smallMaxMessageSize = 1024;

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

/// The codec of a [_Client], that a test can break.
class _Codec implements MessageCodec<Message> {
  /// When set, encodes in place of [wireCodec].
  List<int>? Function(Message message)? onEncode;

  @override
  List<int>? encode(Message message) =>
      (onEncode ?? wireCodec.encode).call(message);

  @override
  Message? decode(List<int> data) => wireCodec.decode(data);
}

/// The least a client adds to a [ConnectionLifecycle].
///
/// An [ErrorMessage] refuses it for good.
class _Client {
  _Client(
    this.time, {
    void Function(Message, ScriptedConnection) answer = _accept,
    int? maxReconnectAttempts,
    int maxBufferSize = Protocol.maxBufferSize,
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
      codec: CompressedCodec(codec, compressor: NoCompression.instance),
      openingType: RelayMessageType.relayHello,
      open: () => _handshake.perform(
        send: () => hidesOpeningFailure ? tryCatchIgnore(_hello) : _hello(),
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
      maxBufferSize: maxBufferSize,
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
        lifecycle.sessionId = message.sessionId;
        _handshake.succeed();
        if (import case final import?) {
          unawaited(
            lifecycle.importServedState(
              import,
              laterFailureIsError: laterFailureIsError,
            ),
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
  final _Codec codec = _Codec();
  final HandshakeGate _handshake = HandshakeGate();
  late final ConnectionLifecycle lifecycle;

  /// Runs before each transport is built: it can throw.
  void Function()? onBuild;

  /// Runs in each dial: it can wait, or throw to fail the dial.
  Future<void> Function()? onDial;

  /// Runs in each reconnect, before its connect: it can wait, or throw.
  Future<void> Function()? onReconnect;

  /// Imports the state of each welcome, and tells whether it went in.
  FutureOr<bool> Function()? import;

  /// Whether a later import that fails moves the status to error.
  bool laterFailureIsError = true;

  /// Whether the opening message fails in silence, as one with no encoding
  /// does in a build without asserts.
  bool hidesOpeningFailure = false;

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

  Future<void> _hello() => lifecycle.send(
        RelayHelloMessage(documentId: _documentId, author: PeerId.generate()),
        attemptReconnect: false,
      );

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

  /// Sends [message] and returns its error, `null` when it is sent.
  Future<Object?> failureOf(Message message) => time.complete(
        () => send(message).then<Object?>(
          (_) => null,
          onError: (Object error) => error,
        ),
      );

  /// Sends a message of a bit more than [bytes].
  Future<void> upload(int bytes) => time.complete(() => send(_message(bytes)));
}

final _ping = Message.ping(documentId: _documentId, timestamp: 0);

final _pong = Message.pong(
  documentId: _documentId,
  originalTimestamp: 0,
  responseTimestamp: 0,
);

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
    int maxBufferSize = Protocol.maxBufferSize,
    int maxMessageSize = Protocol.maxMessageSize,
  }) =>
      fakeTime(
        (time) => body(
          time.run(
            () => _Client(
              time,
              answer: answer,
              maxReconnectAttempts: maxReconnectAttempts,
              maxBufferSize: maxBufferSize,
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

    test('a large upload gets the time it needs', () {
      return withClient((client, time) async {
        expect(await client.connect(), isTrue);
        await client.upload(Liveness.minUploadRate * 4);

        await time.elapse(_pingTimeout * 6);

        expect(client.lostAt, [_pingTimeout * 5 + _pingInterval]);
      });
    });

    test('an import that blocks for long does not lose the connection', () {
      return withClient(answer: _acceptAndPong, (client, time) async {
        client.import = () {
          time.async.elapseBlocking(_pingTimeout * 2);
          return true;
        };
        expect(await client.connect(), isTrue);

        await time.elapse(_pingTimeout);

        expect(client.faults, isEmpty);
        expect(client.status, ConnectionStatus.connected);
      });
    });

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
        // The failed reconnects never move it to error.
        expect(client.statuses, [
          ConnectionStatus.connecting,
          ConnectionStatus.error,
          ConnectionStatus.reconnecting,
          ConnectionStatus.connected,
        ]);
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
        expect(client.statuses, [
          ConnectionStatus.error,
          ConnectionStatus.reconnecting,
          ConnectionStatus.connected,
        ]);
      });
    });

    test('a lost connection and a failed one have their own reason', () {
      return withClient(answer: _acceptAndPong, (client, time) async {
        client.onDial =
            () async => client.dialedAt.length == 2 ? unreachable() : null;
        expect(await client.connect(), isTrue);

        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.elapse(const Duration(seconds: 1));

        expect(
          client.faults.map((fault) => fault.reason),
          [ClientStrings.connectionLost, ClientStrings.connectionFailed],
        );
      });
    });

    test('the session id stays until the next opening', () {
      var sessions = 0;
      return withClient(
        answer: (message, connection) {
          if (message is RelayHelloMessage) {
            connection.push(
              RelayWelcomeMessage(
                documentId: _documentId,
                sessionId: 'session-${++sessions}',
                changes: const [],
                seq: 0,
                logLength: 0,
                compact: false,
              ),
            );
          }
        },
        (client, time) async {
          expect(await client.connect(), isTrue);
          client.connector.lastOpened.receiveError(StateError('broken'));
          await time.flush();
          expect(client.status, ConnectionStatus.reconnecting);
          expect(client.lifecycle.sessionId, 'session-1');

          await time.elapse(_reconnectDelay(0));
          expect(client.lifecycle.sessionId, 'session-2');

          await client.disconnect();
          expect(client.lifecycle.sessionId, isNull);
        },
      );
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
        // The loss, then each of the five dials.
        expect(
          client.connectionLostAt.map((at) => at.inMilliseconds),
          [0, 100, 300, 600, 1000, 1500],
        );
        expect(time.async.pendingTimers, isEmpty);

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
          client.import = () => true;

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
        await time.flush();
        expect(time.async.pendingTimers, hasLength(1));
        await time.elapse(const Duration(seconds: 1));

        expect(client.uncaught, hasLength(1));
        expect(reconnects, 2);
      });
    });

    test('an opening reply too large ends a reconnect that waits', () {
      return withClient(
        maxMessageSize: _smallMaxMessageSize,
        answer: (_, connection) => connection.receive(_oversized),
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
    test('on a connection in error replaces it', () {
      return withClient(answer: _acceptAndPong, (client, time) async {
        client.import = () => false;
        expect(await client.connect(), isTrue);
        expect(client.status, ConnectionStatus.error);
        final replaced = client.connector.lastOpened;

        client.import = null;
        expect(await client.connect(), isTrue);
        await time.elapse(_pingInterval * 3);

        expect(replaced.isClosed, isTrue);
        expect(client.status, ConnectionStatus.connected);
        expect(client.pings, 3);
      });
    });

    test('a loss is told after an opening that had a fault of its own', () {
      return withClient(answer: (_, __) {}, (client, time) async {
        final connecting = time.run(client.lifecycle.connect);
        await time.flush();
        client.lifecycle.markLossExplained();
        client.connector.lastOpened.push(_welcome);
        expect(await time.complete(() => connecting), isTrue);

        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.flush();

        expect(client.faults.single.reason, ClientStrings.connectionLost);
      });
    });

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
          final messages = time.run(client.lifecycle.messages.toList);
          time.run(client.dispose);
          if (ended) {
            await time.flush();
          }

          expect(await client.connect(), isFalse);
          await time.elapse(const Duration(minutes: 1));

          expect(await time.complete(() => messages), isEmpty);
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
    test('without a connection fails and changes nothing', () {
      return withClient((client, time) async {
        for (final message in [_pong, _message(1)]) {
          expect(await client.failureOf(message), isStateError);
        }

        expect(client.statuses, isEmpty);
        expect(client.connectionLostAt, isEmpty);
        expect(client.dialedAt, isEmpty);
      });
    });

    /// Sends three [message]s on a connection that takes only the first.
    ///
    /// The result opens the connection again and returns the error of each
    /// send, `null` for one that ended with none.
    Future<Future<List<Object?>> Function()> sendAndWait(
      _Client client,
      FakeTime time,
      Message message,
    ) async {
      final gate = client.connector.lastOpened.gate = Completer<void>();
      final sending = time.run(
        () => Future.wait([
          for (var i = 0; i < 3; i++)
            client
                .send(message)
                .then<Object?>((_) => null, onError: (Object error) => error),
        ]),
      );
      await time.flush();
      return () {
        gate.complete();
        return time.complete(() => sending);
      };
    }

    final ends = <String, Future<void> Function(_Client, FakeTime)>{
      'is lost': (client, time) async {
        client.connector.lastOpened.receiveError(StateError('broken'));
        await time.flush();
      },
      'is closed': (client, time) => client.disconnect(),
      'is replaced': (client, time) async {
        client._updateStatus(ConnectionStatus.error);
        expect(await client.connect(), isTrue);
      },
    };
    for (final MapEntry(key: name, value: end) in ends.entries) {
      test('messages that wait on a connection that $name end with it', () {
        return withClient((client, time) async {
          expect(await client.connect(), isTrue);
          final finish = await sendAndWait(client, time, _message(1));

          await end(client, time);

          expect(await finish(), everyElement(isNull));
          await time.elapse(_reconnectDelay(0));
          final sent = [
            for (final connection in client.connector.opened)
              ...connection.sentMessages,
          ];
          expect(sent.whereType<ErrorMessage>(), hasLength(1));
        });
      });
    }

    test('an opening reply too large ends the connect and what waits', () {
      return withClient(
        maxMessageSize: _smallMaxMessageSize,
        answer: (_, __) {},
        (client, time) async {
          final connecting = time.run(client.lifecycle.connect);
          await time.flush();
          final finish = await sendAndWait(client, time, _pong);

          client.connector.lastOpened.receive(_oversized);

          expect(await time.complete(() => connecting), isFalse);
          expect(time.async.elapsed, Duration.zero);
          expect(await finish(), everyElement(isNull));
          expect(client.status, ConnectionStatus.error);
          expect(client.connector.lastOpened.isClosed, isTrue);
        },
      );
    });

    test('over maxBufferSize fails and replaces the connection', () {
      return withClient(maxBufferSize: 1024, (client, time) async {
        expect(await client.connect(), isTrue);

        final error = await client.failureOf(_message(1024));

        expect(error, isA<OutboundBufferOverflow>());
        expect(client.faults.single.kind, SyncFaultKind.connection);
        expect(client.faults.single.error, same(error));
        await time.elapse(_reconnectDelay(0));
        expect(client.dialedAt, [Duration.zero, _reconnectDelay(0)]);
        expect(client.status, ConnectionStatus.connected);
      });
    });

    test('of an opening message over maxBufferSize tells of the overflow', () {
      return withClient(maxBufferSize: 1, (client, time) async {
        expect(await client.connect(), isFalse);

        expect(client.faults.single.error, isA<OutboundBufferOverflow>());
      });
    });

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

    test('that fails while a connect replaces its connection is no loss', () {
      return withClient(answer: _acceptAndPong, (client, time) async {
        final sending = await sendInFlight(client, time);
        final replaced = client.connector.lastOpened;
        final closing = replaced.firstCloseGate = Completer<void>();
        client._updateStatus(ConnectionStatus.error);
        client.statuses.clear();
        final connecting = time.run(client.lifecycle.connect);
        await time.flush();
        final failures = time.run(
          () => Future.wait([
            for (final sent in [sending.sent, client.send(_message(1))])
              sent.then<Object?>((_) => null, onError: (Object error) => error),
          ]),
        );

        replaced.gate!.completeError(StateError('broken'));
        expect(await time.complete(() => failures), everyElement(isStateError));
        closing.complete();
        expect(await time.complete(() => connecting), isTrue);
        await time.elapse(const Duration(minutes: 1));

        expect(client.faults, isEmpty);
        expect(client.connectionLostAt, isEmpty);
        expect(client.dialedAt, hasLength(2));
        expect(client.statuses, [
          ConnectionStatus.reconnecting,
          ConnectionStatus.connected,
        ]);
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

        final failure = await client.failureOf(_message(1));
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

  group('ConnectionLifecycle importServedState', () {
    test('a first state that fails holds the error until a later one', () {
      return withClient((client, time) async {
        client.import = () => false;
        expect(await client.connect(), isTrue);
        expect(await client.failureOf(_message(1)), isNull);
        expect(client.status, ConnectionStatus.error);

        client.import = () => true;
        client.connector.lastOpened.push(_welcome);
        await time.flush();
        expect(client.status, ConnectionStatus.connected);

        // The next error is not held.
        client._updateStatus(ConnectionStatus.error);
        expect(await client.failureOf(_message(1)), isNull);
        expect(client.status, ConnectionStatus.connected);
      });
    });

    for (final (laterFailureIsError, status) in [
      (true, ConnectionStatus.error),
      (false, ConnectionStatus.connected),
    ]) {
      test(
          'a later state that fails leaves it ${status.name} when '
          'laterFailureIsError is $laterFailureIsError', () {
        return withClient((client, time) async {
          client
            ..import = (() => true)
            ..laterFailureIsError = laterFailureIsError;
          expect(await client.connect(), isTrue);

          client.import = () => false;
          client.connector.lastOpened.push(_welcome);
          await time.flush();
          expect(client.status, status);

          expect(await client.failureOf(_message(1)), isNull);
          expect(client.status, ConnectionStatus.connected);
        });
      });
    }

    for (final reconnected in [false, true]) {
      test(
          'an import that ends after its connection, '
          '${reconnected ? 'on the next one' : 'before the next one'}, '
          'changes nothing', () {
        return withClient((client, time) async {
          final imported = Completer<bool>();
          client.import = () => imported.future;
          expect(await client.connect(), isTrue);
          client.import = null;
          client.connector.lastOpened.receiveError(StateError('broken'));
          await time.elapse(reconnected ? _reconnectDelay(0) : Duration.zero);
          final status = client.status;
          expect(
            status,
            reconnected
                ? ConnectionStatus.connected
                : ConnectionStatus.reconnecting,
          );

          imported.complete(false);
          await time.flush();

          expect(client.status, status);
        });
      });
    }
  });

  group('ConnectionLifecycle fault', () {
    final unreadable = <String, ({List<int> frame, String reason})>{
      'a frame that is no message': (
        frame: utf8.encode('{'),
        reason: ClientStrings.readFrame,
      ),
      'a message of an unknown type': (
        frame: utf8.encode('{"type": 99}'),
        reason: ClientStrings.readFrame,
      ),
      'a message too large': (
        frame: _oversized,
        reason: ClientStrings.joinFragments,
      ),
    };
    for (final MapEntry(key: name, value: (:frame, :reason))
        in unreadable.entries) {
      test('$name is one data fault, and the next one is read', () {
        return withClient(
          maxMessageSize: _smallMaxMessageSize,
          (client, time) async {
            expect(await client.connect(), isTrue);
            final messages = <Message>[];
            client.lifecycle.messages.listen(messages.add);

            client.connector.lastOpened
              ..receive(frame)
              ..push(_ping);
            await time.flush();

            expect(client.faults.single.kind, SyncFaultKind.data);
            expect(client.faults.single.reason, reason);
            expect(messages, [isA<PingMessage>()]);
            expect(client.status, ConnectionStatus.connected);
          },
        );
      });
    }

    test('a message of a plugin this client lacks is no fault', () {
      return withClient((client, time) async {
        expect(await client.connect(), isTrue);

        client.connector.lastOpened.receive(
          utf8.encode('{"type": ${MessageTypeValue.firstPluginValue}}'),
        );
        await time.flush();

        expect(client.faults, isEmpty);
      });
    });

    final encodings = <String, List<int>? Function(Message)>{
      'has no encoding': (_) => null,
      'fails to encode': (_) => throw StateError('encode'),
    };
    for (final MapEntry(key: name, value: encode) in encodings.entries) {
      test('a message that $name is one data fault, apart from a loss', () {
        return withClient((client, time) async {
          expect(await client.connect(), isTrue);

          client.codec.onEncode = encode;
          final error = await client.failureOf(_message(1));

          expect(error, isStateError);
          expect(client.faults.single.kind, SyncFaultKind.data);
          expect(client.faults.single.error, same(error));
          expect(client.status, ConnectionStatus.connected);

          client.connector.lastOpened.receiveError(StateError('broken'));
          await time.flush();

          expect(client.faults.last.kind, SyncFaultKind.connection);
        });
      });
    }

    test('an opening message with no encoding is told once', () {
      return withClient((client, time) async {
        client
          ..codec.onEncode = ((_) => null)
          ..hidesOpeningFailure = true;

        expect(await client.connect(), isFalse);

        expect(time.async.elapsed, Protocol.handshakeTimeout);
        expect(client.faults.single.kind, SyncFaultKind.data);
        expect(client.status, ConnectionStatus.reconnecting);
      });
    });

    test('a pong that fails to encode during a disconnect is not told', () {
      return withClient((client, time) async {
        expect(await client.connect(), isTrue);
        client.connector.lastOpened.firstCloseGate = Completer<void>();
        time.run(() => unawaited(client.lifecycle.disconnect()));

        client.codec.onEncode = (_) => throw StateError('encode');
        expect(await client.failureOf(_pong), isStateError);

        expect(client.faults, isEmpty);
      });
    });
  });

  group('ConnectionLifecycle disconnect', () {
    for (final step in ['dial', 'transport']) {
      test('stops the retries of a first connect with no $step', () {
        return withClient((client, time) async {
          var attempts = 0;
          if (step == 'dial') {
            client.onDial = () {
              attempts++;
              return unreachable();
            };
          } else {
            client.onBuild = () {
              attempts++;
              throw StateError('no transport');
            };
          }

          expect(await client.connect(), isFalse);
          await client.disconnect();
          await time.elapse(const Duration(minutes: 1));

          expect(attempts, 1);
          expect(client.status, ConnectionStatus.disconnected);
        });
      });
    }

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
