// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/central_server.dart';
import 'package:test/test.dart';

import '../../utils/fake_connection.dart';
import '../../utils/original_fault.dart';
import '../../utils/plugin_message.dart';
import '../../utils/scripted_connector.dart';
import '../../utils/server_plugin.dart';
import '../../utils/wire.dart';

/// A session that does nothing with the protocol: this suite is about the
/// host, not about what a session makes of a message.
class _InertSession extends ClientSession {
  _InertSession({
    required super.id,
    required super.connection,
    super.plugins,
    this.eventSource,
    this.rewrite,
  }) : super.base();

  /// Takes the place of the events of the session.
  final Stream<SessionEvent>? eventSource;

  @override
  Stream<SessionEvent> get events => eventSource ?? super.events;

  /// When set, changes each message, one turn later.
  final Message Function(Message message)? rewrite;

  @override
  Future<void> sendMessage(Message message) async {
    if (rewrite case final rewrite?) {
      await Future<void>.microtask(() {});
      return super.sendMessage(rewrite(message));
    }
    return super.sendMessage(message);
  }

  @override
  Future<void> handleTypedMessage(Message message) async {
    registerDocument(message.documentId);
  }
}

/// A host with no transport of its own — the shape an embedder uses.
class _EmbeddedHost extends SessionHostServer<_InertSession> {
  _EmbeddedHost({super.maxFrameSize, super.plugins});

  /// Runs before each session event, and can fail it.
  FutureOr<void> Function(SessionEvent event)? onEvent;

  /// When set, [onDispose] raises it.
  OriginalFault? disposeFault;

  int disposeCalls = 0;

  /// The events of the next sessions, instead of their own.
  Stream<SessionEvent>? eventSource;

  /// What the next sessions do to each message they send.
  Message Function(Message message)? rewrite;

  int get sessionCount => sessions.length;

  Future<void> closeSession(String id) => sessionById(id)!.close();

  void emit(ServerEvent event) => addServerEvent(event);

  void fail(String message, OriginalFault fault) => reportServerError(
        message,
        fault.error,
        fault.stackTrace,
        data: {'id': 1},
      );

  @override
  FutureOr<void> handleSessionEvent(SessionEvent event) {
    final result = onEvent?.call(event);
    return result is Future<void>
        ? result.then((_) => super.handleSessionEvent(event))
        : super.handleSessionEvent(event);
  }

  @override
  Future<void> onDispose() async {
    disposeCalls++;
    disposeFault?.raise();
  }

  @override
  String get debugLabel => '_EmbeddedHost';

  @override
  _InertSession createSession({
    required String id,
    required TransportConnection connection,
  }) {
    return _InertSession(
      id: id,
      connection: connection,
      plugins: plugins,
      eventSource: eventSource,
      rewrite: rewrite,
    );
  }
}

/// A host that claims a transport and forgets to drive it in [forgotten].
class _ForgetfulHost extends _EmbeddedHost {
  _ForgetfulHost(this.forgotten);

  final String forgotten;

  @override
  bool get ownsTransport => true;

  @override
  String get debugLabel => '_ForgetfulHost';

  @override
  Future<void> onStart() async =>
      forgotten == 'onStart' ? super.onStart() : null;

  @override
  Future<void> onStarted() async =>
      forgotten == 'onStarted' ? super.onStarted() : null;

  @override
  Future<void> onStop() async => forgotten == 'onStop' ? super.onStop() : null;
}

/// A host that claims to own its transport, without actually opening one.
class _OwningHost extends _EmbeddedHost {
  _OwningHost({this.failOnStart = false, super.plugins});

  bool failOnStart;
  static final startFault = OriginalFault(Exception('bind failed'));

  /// What the next [onStart] or [onStarted] throws, once.
  Object? startError;
  Object? startedError;

  /// When set, [onStop] raises it after it closed the transport.
  OriginalFault? stopFault;

  /// When set, the hook waits for it.
  Completer<void>? startGate;
  Completer<void>? startedGate;
  Completer<void>? stopGate;

  int startCalls = 0;
  int startedCalls = 0;
  int stopCalls = 0;

  /// The hooks and the events, in the order they ran.
  final List<String> steps = [];

  /// The transports that are open. As a real host, this one keeps only the
  /// last it opened.
  final Set<int> open = {};
  int? _current;

  @override
  bool get ownsTransport => true;

  @override
  String get debugLabel => '_OwningHost';

  @override
  Future<void> onStart() async {
    final transport = ++startCalls;
    steps.add('onStart, running: $isRunning');
    await startGate?.future;
    if (failOnStart) {
      startFault.raise();
    }
    final error = startError;
    if (error != null) {
      startError = null;
      Error.throwWithStackTrace(error, StackTrace.current);
    }
    open.add(_current = transport);
  }

  @override
  Future<void> onStarted() async {
    startedCalls++;
    steps.add('onStarted, running: $isRunning');
    await startedGate?.future;
    final error = startedError;
    if (error != null) {
      startedError = null;
      Error.throwWithStackTrace(error, StackTrace.current);
    }
  }

  @override
  void addServerEvent(ServerEvent event) {
    steps.add(event.type.name);
    super.addServerEvent(event);
  }

  @override
  Future<void> onStop() async {
    stopCalls++;
    await stopGate?.future;
    open.remove(_current);
    _current = null;
    stopFault?.raise();
  }
}

/// A plugin that runs [onClosed] when a session closes.
class _ClosingPlugin extends TestServerPlugin {
  _ClosingPlugin() : super('closing');

  void Function()? onClosed;

  @override
  void onSessionClosed(ClientSession session) {
    super.onSessionClosed(session);
    onClosed?.call();
  }
}

/// Disposes [host] at the end of the test: a session keeps a timer.
H _open<H extends _EmbeddedHost>(H host) {
  addTearDown(host.dispose);
  return host;
}

/// Subscribes [connection] to [documentId].
Future<void> _subscribe(
  FakeTransportConnection connection, [
  String documentId = 'doc',
]) {
  connection.receive(
    wireCodec.encode(Message.ping(documentId: documentId, timestamp: 0))!,
  );
  return pumpEventQueue();
}

/// Accepts a connection, subscribed to [documentId].
Future<FakeTransportConnection> _accept(
  _EmbeddedHost host,
  String sessionId, [
  String documentId = 'doc',
]) async {
  final connection = FakeTransportConnection();
  host.acceptConnection(connection, sessionId: sessionId);
  await _subscribe(connection, documentId);
  return connection;
}

Message _message([String text = 'y']) =>
    Message.error(documentId: 'doc', code: 'x', message: text);

/// The texts of the [_message]s that reached [connection].
List<String> _textsOf(FakeTransportConnection connection) => [
      for (final message
          in connection.sent.messages(wireCodec).cast<ErrorMessage>())
        message.message,
    ];

void main() {
  group('SessionHostServer', () {
    late _EmbeddedHost host;

    setUp(() {
      host = _open(_EmbeddedHost());
    });

    test('refuses a maxFrameSize below the fragment minimum', () {
      expect(
        () => _EmbeddedHost(maxFrameSize: 1023),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            startsWith('[FrameFragmenter]'),
          ),
        ),
      );
    });

    test('starts out idle', () {
      expect(host.state, SessionHostState.idle);
      expect(host.isRunning, isFalse);
    });

    test('start() marks the host running and reports it', () async {
      final events = <ServerEvent>[];
      host.serverEvents.listen(events.add);

      expect(await host.start(), isTrue);
      await pumpEventQueue();

      expect(host.state, SessionHostState.running);
      expect(events.single.type, ServerEventType.started);
    });

    test('start() is idempotent', () async {
      final events = <ServerEvent>[];
      host.serverEvents.listen(events.add);

      expect(await host.start(), isTrue);
      expect(await host.start(), isTrue);
      await pumpEventQueue();

      expect(
        events.where((e) => e.type == ServerEventType.started),
        hasLength(1),
      );
    });

    test('acceptConnection registers a session and reports the client',
        () async {
      final events = <ServerEvent>[];
      host.serverEvents.listen(events.add);
      await host.start();

      final connection = FakeTransportConnection();
      final session = host.acceptConnection(connection);
      await pumpEventQueue();

      expect(session, isNotNull);
      expect(connection.isClosed, isFalse);

      final connected =
          events.where((e) => e.type == ServerEventType.clientConnected);
      expect(connected, hasLength(1));
      expect(connected.single.data?['clientId'], session!.id);
    });

    test('the first connection starts an embedded host implicitly', () async {
      final events = <ServerEvent>[];
      host.serverEvents.listen(events.add);

      final session = host.acceptConnection(FakeTransportConnection());
      host.acceptConnection(FakeTransportConnection());
      await pumpEventQueue();

      expect(session, isNotNull);
      expect(host.state, SessionHostState.running);
      // The host must be up before the client is announced, otherwise work
      // gated on `isRunning` would skip the very first session.
      expect(
        events.map((e) => e.type).toList(),
        [
          ServerEventType.started,
          ServerEventType.clientConnected,
          ServerEventType.clientConnected,
        ],
      );
    });

    test('a stopped host refuses and closes the connection', () async {
      await host.start();
      await host.stop();

      final events = <ServerEvent>[];
      host.serverEvents.listen(events.add);

      final connection = FakeTransportConnection();
      expect(host.acceptConnection(connection), isNull);
      await pumpEventQueue();

      expect(connection.isClosed, isTrue);
      expect(events.single.type, ServerEventType.error);
      expect(events.single.message, contains('stopped'));
    });

    test('a duplicate session id is refused, leaving the first session alone',
        () async {
      await host.start();
      final events = <ServerEvent>[];
      host.serverEvents.listen(events.add);

      final first = FakeTransportConnection();
      expect(host.acceptConnection(first, sessionId: 'fixed'), isNotNull);

      final second = FakeTransportConnection();
      expect(host.acceptConnection(second, sessionId: 'fixed'), isNull);
      await pumpEventQueue();

      // The impostor is hung up on; the session that got there first keeps
      // its connection.
      expect(second.isClosed, isTrue);
      expect(first.isClosed, isFalse);
      final refusal = events.singleWhere((e) => e.type.isError);
      expect(refusal.message, contains('fixed is already in use'));

      await host.sendMessageToClient(
        'fixed',
        Message.ping(documentId: 'doc', timestamp: 0),
      );
      expect(first.sent, hasLength(1));
      expect(second.sent, isEmpty);
    });

    test('stop() closes every session', () async {
      await host.start();

      final a = FakeTransportConnection();
      final b = FakeTransportConnection();
      host
        ..acceptConnection(a)
        ..acceptConnection(b);

      await host.stop();
      await pumpEventQueue();

      expect(a.isClosed, isTrue);
      expect(b.isClosed, isTrue);
      expect(host.state, SessionHostState.stopped);
    });

    test('a stopped host can start again', () async {
      await host.start();
      await host.stop();

      expect(await host.start(), isTrue);
      expect(host.state, SessionHostState.running);
      expect(host.acceptConnection(FakeTransportConnection()), isNotNull);
    });

    test('dispose() closes the event stream', () async {
      await host.start();

      var done = false;
      host.serverEvents.listen((_) {}, onDone: () => done = true);

      await host.dispose();
      await pumpEventQueue();

      expect(done, isTrue);
    });

    test('a disposed host cannot be started again', () async {
      await host.dispose();

      expect(await host.start(), isFalse);
      expect(host.state, SessionHostState.disposed);
    });

    group('broadcastMessage', () {
      late List<ServerEvent> events;

      setUp(() {
        events = [];
        host.serverEvents.listen(events.add);
      });

      /// Who each broadcast reached, in order.
      List<Object?> reached() => [
            for (final event in events)
              if (event.type == ServerEventType.messageBroadcasted)
                event.data!['sessionsReached'],
          ];

      test('skips unsubscribed and excluded sessions', () async {
        final reached = await _accept(host, 'reached');
        final excluded = await _accept(host, 'excluded');
        final unsubscribed = await _accept(host, 'unsubscribed', 'other');

        final message = _message();
        await host.broadcastMessage(message, excludeClientIds: ['excluded']);
        await pumpEventQueue();

        expect(
          reached.sent.messages(wireCodec).single.toJson(),
          message.toJson(),
        );
        expect(excluded.sent, isEmpty);
        expect(unsubscribed.sent, isEmpty);
        expect(events.last.type, ServerEventType.messageBroadcasted);
        expect(events.last.data, {
          'documentId': 'doc',
          'sessionsReached': ['reached'],
          'message': message.toJson(),
        });
      });

      test('is not reported when it reaches nobody', () async {
        await _accept(host, 'unsubscribed', 'other');

        await host.broadcastMessage(_message());
        await pumpEventQueue();

        expect(reached(), isEmpty);
      });

      test('a client that is stuck delays no other', () async {
        final stuck = await _accept(host, 'stuck');
        final healthy = await _accept(host, 'healthy');
        final gate = stuck.gate = Completer<void>();

        final sending = host.broadcastMessage(_message());
        await pumpEventQueue();
        expect(_textsOf(healthy), ['y']);

        gate.complete();
        await sending;
        await pumpEventQueue();
        expect(reached(), [
          ['stuck', 'healthy'],
        ]);
      });

      test('two keep their order for every client, whoever they exclude',
          () async {
        final stuck = await _accept(host, 'stuck');
        final healthy = await _accept(host, 'healthy');
        final both = await _accept(host, 'both');
        final gate = stuck.gate = both.gate = Completer<void>();

        final sending = [
          host.broadcastMessage(_message('1')),
          host.broadcastMessage(_message('2'), excludeClientIds: ['stuck']),
        ];
        await pumpEventQueue();
        gate.complete();
        await Future.wait(sending);

        expect(_textsOf(stuck), ['1']);
        expect(_textsOf(healthy), ['1', '2']);
        expect(_textsOf(both), ['1', '2']);
      });

      test('a send that fails is reported once, and the others are reached',
          () async {
        final fault = OriginalFault();
        final first = await _accept(host, 'first');
        final failing = await _accept(host, 'failing');
        final last = await _accept(host, 'last');

        failing.sendFault = fault;
        await host.broadcastMessage(_message());
        await pumpEventQueue();

        expect(_textsOf(first), ['y']);
        expect(_textsOf(last), ['y']);
        expect(reached(), [
          ['first', 'last'],
        ]);
        // The one of the session, and the one of the broadcast.
        final errors = events.where((e) => e.type.isError).toList();
        expect(errors, hasLength(2));
        expect(errors, everyElement(fault.isCarried));
        expect(
          errors.map((e) => e.data).nonNulls.single,
          {'clientId': 'failing', 'documentId': 'doc'},
        );
      });

      test('a message with no encoding reaches nobody', () async {
        await _accept(host, 'first');

        await host.broadcastMessage(const PluginMessage(documentId: 'doc'));
        await pumpEventQueue();

        expect(events.last.type, ServerEventType.error);
        expect(reached(), isEmpty);
      });

      test('a session that has just closed is not reached', () async {
        await _accept(host, 'closed');
        final open = await _accept(host, 'open');

        unawaited(host.closeSession('closed'));
        await host.broadcastMessage(_message());
        await pumpEventQueue();

        expect(_textsOf(open), ['y']);
        expect(reached(), [
          ['open'],
        ]);
      });

      test('a message dropped as its session closes does not reach it',
          () async {
        final closed = await _accept(host, 'closed');
        await _accept(host, 'open');
        final gate = closed.gate = Completer<void>();
        final sending = [
          host.broadcastMessage(_message('1')),
          host.broadcastMessage(_message('2')),
        ];
        await pumpEventQueue();

        await host.closeSession('closed');
        gate.complete();
        await Future.wait(sending);
        await pumpEventQueue();

        expect(_textsOf(closed), ['1']);
        // The second broadcast ends first.
        expect(reached(), [
          ['open'],
          ['closed', 'open'],
        ]);
      });

      test('goes through the sendMessage a session overrides', () async {
        host.rewrite = (_) => _message('rewritten');
        await _accept(host, 'closed');
        final open = await _accept(host, 'open');

        final sending = host.broadcastMessage(_message());
        unawaited(host.closeSession('closed'));
        await sending;
        await pumpEventQueue();

        expect(_textsOf(open), ['rewritten']);
        expect(reached(), [
          ['open'],
        ]);
      });
    });

    test('a client that leaves is reported once, and its session dropped',
        () async {
      final events = <ServerEvent>[];
      host.serverEvents.listen(events.add);
      final connection = FakeTransportConnection();
      var ended = false;
      host
          .acceptConnection(connection, sessionId: 'fixed')!
          .events
          .listen((_) {}, onDone: () => ended = true);

      await connection.peerCloses();
      await pumpEventQueue();

      expect(ended, isTrue);

      final left = events.where((e) => e.type.isClientDisconnected);
      expect(left.single.message, contains('fixed'));
      // The id is free again.
      expect(
        host.acceptConnection(FakeTransportConnection(), sessionId: 'fixed'),
        isNotNull,
      );
    });
  });

  // An unhandled error in the zone fails each of these tests.
  group('SessionHostServer faults', () {
    late OriginalFault fault;
    late _EmbeddedHost host;
    late List<ServerEvent> events;

    void startHost({List<ServerSyncPlugin>? plugins}) {
      host = _open(_EmbeddedHost(plugins: plugins));
      events = [];
      host.serverEvents.listen(events.add);
    }

    setUp(() {
      fault = OriginalFault();
      startHost();
    });

    List<ServerEvent> errors() =>
        events.where((e) => e.type == ServerEventType.error).toList();

    test('an error of a session keeps its cause', () async {
      final connection = FakeTransportConnection();
      host.acceptConnection(connection);

      connection.receiveError(fault.error, fault.stackTrace);
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
    });

    test('an error on the event stream of a session keeps the error', () async {
      final connection = FakeTransportConnection();
      host
        ..eventSource = Stream.error(fault.error)
        ..acceptConnection(connection, sessionId: 'session-1');
      await pumpEventQueue();

      expect(errors().single.error, same(fault.error));
      expect(errors().single.data, {'clientId': 'session-1'});
      // The stream ended, and its session with it.
      expect(connection.isClosed, isTrue);
      expect(host.sessionCount, 0);
    });

    for (final (name, handler) in <(String, FutureOr<void> Function())>[
      ('at once', () => OriginalFault().raise()),
      (
        'later',
        () => Future.error(
              StateError('late'),
              StackTrace.fromString('the original trace'),
            )
      ),
    ]) {
      test('a session event handler that fails $name is reported', () async {
        host.onEvent = (_) => handler();
        final session = host.acceptConnection(FakeTransportConnection())!;

        await session.sendMessage(Message.ping(documentId: '', timestamp: 0));
        await session.close();
        await pumpEventQueue();

        expect(errors().single.error, isA<StateError>());
        expect('${errors().single.stackTrace}', contains('the original trace'));
        expect(errors().single.data, {'clientId': session.id});
      });
    }

    test('a handler that fails after dispose is silent', () async {
      final gate = Completer<void>();
      host
        ..onEvent = ((_) => gate.future)
        ..acceptConnection(FakeTransportConnection());

      await host.dispose();
      gate.completeError(fault.error, fault.stackTrace);
      await pumpEventQueue();

      expect(errors(), isEmpty);
    });

    test('reportServerError emits, and is silent after dispose', () async {
      host.fail('broken', fault);
      await host.dispose();
      host.fail('broken', fault);
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
      expect(errors().single.message, 'broken');
      expect(errors().single.data, {'id': 1});
    });

    test('a failure of onNewSession reaches the host', () async {
      startHost(
        plugins: [
          TestServerPlugin('broken', failsIn: 'onNewSession', fault: fault),
        ],
      );

      host.acceptConnection(FakeTransportConnection());
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
    });

    test('a plugin that throws in dispose stops nothing else', () async {
      final healthy = TestServerPlugin('healthy');
      startHost(
        plugins: [
          TestServerPlugin('broken', failsIn: 'dispose', fault: fault),
          healthy,
        ],
      );
      var done = false;
      host.serverEvents.listen((_) {}, onDone: () => done = true);

      await host.dispose();
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
      expect(errors().single.message, contains('broken'));
      expect(healthy.calls, ['dispose']);
      expect(host.disposeCalls, 1);
      expect(done, isTrue);
    });

    test('an onDispose that fails keeps its cause', () async {
      host.disposeFault = fault;

      await host.dispose();
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
    });
  });

  group('SessionHostServer, owning its transport', () {
    test('start() binds, then announces, then listens', () async {
      final host = _open(_OwningHost());

      expect(await host.start(), isTrue);

      expect(host.steps, [
        'onStart, running: false',
        'started',
        'onStarted, running: true',
      ]);
    });

    test('a failed bind reports an error and does not run', () async {
      final host = _open(_OwningHost(failOnStart: true));
      final events = <ServerEvent>[];
      host.serverEvents.listen(events.add);

      expect(await host.start(), isFalse);
      await pumpEventQueue();

      expect(host.state, SessionHostState.idle);
      expect(host.startedCalls, 0);
      expect(events.single.type, ServerEventType.error);
      expect(events.single.message, contains('bind failed'));
      expect(events.single, _OwningHost.startFault.isCarried);
    });

    for (final hook in ['onStart', 'onStarted', 'onStop']) {
      test('a host that owns its transport must override $hook', () async {
        final host = _open(_ForgetfulHost(hook));

        // A programming error, so it is thrown rather than turned into an
        // error event like a failed bind.
        await expectLater(
          host.start().then((_) => host.stop()),
          throwsA(
            isA<UnimplementedError>().having(
              (e) => e.message,
              'message',
              contains('$hook() is not overridden'),
            ),
          ),
        );
        expect(host.isRunning, isFalse);
      });
    }

    test('it refuses a connection it was handed before starting', () async {
      final host = _open(_OwningHost());

      final connection = FakeTransportConnection();
      expect(host.acceptConnection(connection), isNull);
      await pumpEventQueue();

      expect(connection.isClosed, isTrue);
      expect(host.state, SessionHostState.idle);
    });
  });

  group(
    'SessionHostServer, lifecycle calls that overlap',
    () {
      late _OwningHost host;
      late List<ServerEvent> events;

      setUp(() {
        host = _open(_OwningHost());
        events = [];
        host.serverEvents.listen(events.add);
      });

      int started() =>
          events.where((e) => e.type == ServerEventType.started).length;

      test('two starts share one', () async {
        expect(await Future.wait([host.start(), host.start()]), [true, true]);
        await pumpEventQueue();

        expect(host.startCalls, 1);
        expect(started(), 1);
      });

      test('a stop during a start closes what the start opens', () async {
        final gate = host.startGate = Completer<void>();
        final starting = host.start();
        var stopped = false;
        final stopping = host.stop().then((_) => stopped = true);
        await pumpEventQueue();
        expect(stopped, isFalse);

        gate.complete();
        expect(await starting, isTrue);
        await stopping;

        expect(host.open, isEmpty);
        expect(host.state, SessionHostState.stopped);
      });

      test('a start during a stop waits for it', () async {
        await host.start();
        final gate = host.stopGate = Completer<void>();
        final stopping = host.stop();
        final starting = host.start();
        await pumpEventQueue();
        expect(host.startCalls, 1);

        gate.complete();
        await stopping;
        expect(await starting, isTrue);

        expect(host.open, {2});
        expect(host.state, SessionHostState.running);
      });

      test('the last of the calls made together wins', () async {
        final calls = [host.start(), host.stop(), host.start()];
        await Future.wait(calls);
        expect(host.state, SessionHostState.running);
        expect(host.open, hasLength(1));

        await host.stop();
        await Future.wait([host.start(), host.stop()]);
        expect(host.state, SessionHostState.stopped);
        expect(host.open, isEmpty);
      });

      for (final (hook, fail) in <(String, void Function(_OwningHost, Object))>[
        ('onStart', (h, error) => h.startError = error),
        ('onStarted', (h, error) => h.startedError = error),
      ]) {
        for (final (kind, error, outcome, reported) in [
          ('an exception', Exception('no'), completion(isFalse), 1),
          ('an error', StateError('no'), throwsStateError, 0),
        ]) {
          test('a start whose $hook throws $kind can be retried', () async {
            fail(host, error);
            await expectLater(host.start(), outcome);
            await pumpEventQueue();
            expect(
              events.where((e) => identical(e.error, error)),
              hasLength(reported),
            );
            expect(host.isRunning, isFalse);
            expect(host.open, isEmpty);

            expect(await host.start(), isTrue);
            expect(host.startCalls, 2);
            expect(host.open, {2});
          });
        }
      }

      test('a start that fails closes the sessions it accepted', () async {
        final gate = host.startedGate = Completer<void>();
        host.startedError = Exception('no');
        final starting = host.start();
        await pumpEventQueue();
        final connection = FakeTransportConnection();
        expect(host.acceptConnection(connection), isNotNull);

        gate.complete();
        expect(await starting, isFalse);

        expect(connection.isClosed, isTrue);
        expect(host.sessionCount, 0);
      });

      test('the end of a start leaves alone a later one', () async {
        final firstGate = host.startGate = Completer<void>();
        final first = host.start();
        final stopping = host.stop();
        final last = host.start();
        final lastGate = host.startGate = Completer<void>();
        firstGate.complete();
        await Future.wait([first, stopping]);
        await pumpEventQueue();
        expect(host.startCalls, 2);

        expect(host.start(), same(last));

        lastGate.complete();
        expect(await last, isTrue);
        expect(host.startCalls, 2);
      });

      test('two stops share one', () async {
        await host.start();
        final gate = host.stopGate = Completer<void>();
        final stopping = host.stop();

        expect(host.stop(), same(stopping));

        gate.complete();
        await stopping;
        expect(host.stopCalls, 1);
      });

      test('a stop that failed leaves nothing to stop', () async {
        await host.start();
        host.stopFault = OriginalFault();
        await expectLater(host.stop(), throwsStateError);

        await host.stop();

        expect(host.stopCalls, 1);
      });

      test('a dispose during a start leaves nothing open', () async {
        final gate = host.startGate = Completer<void>();
        final first = host.start();
        final second = host.start();
        final disposing = host.dispose();
        gate.complete();

        expect(await first, isFalse);
        expect(await second, isFalse);
        await disposing;
        await pumpEventQueue();

        expect(host.startCalls, 1);
        expect(started(), 0);
        expect(host.open, isEmpty);
        expect(host.state, SessionHostState.disposed);
      });

      test('no start opens a transport once dispose is called', () async {
        await host.start();
        final gate = host.stopGate = Completer<void>();
        final stopping = host.stop();
        final waiting = host.start();
        final disposing = host.dispose();
        final late = host.start();
        gate.complete();

        expect(await waiting, isFalse);
        expect(await late, isFalse);
        await Future.wait([stopping, disposing]);

        expect(host.startCalls, 1);
        expect(host.open, isEmpty);
        expect(host.state, SessionHostState.disposed);
      });

      for (final (name, close)
          in <(String, Future<void> Function(_OwningHost))>[
        ('stop', (h) => h.stop()),
        ('dispose', (h) => h.dispose()),
      ]) {
        test('$name ignores the error of the start it waits for', () async {
          final gate = host.startGate = Completer<void>();
          host.startError = StateError('no');
          final failed = expectLater(host.start(), throwsStateError);
          var closed = false;
          final closing = close(host).then((_) => closed = true);
          await pumpEventQueue();
          expect(closed, isFalse);

          gate.complete();
          await failed;
          await closing;

          expect(host.stopCalls, 0);
          expect(host.open, isEmpty);
        });
      }

      test('stop() with no start under way stops at once', () async {
        await host.start();

        final stopping = host.stop();

        expect(host.state, SessionHostState.stopped);
        await stopping;
      });

      test('a host with no transport of its own starts at once', () async {
        final embedded = _open(_EmbeddedHost());

        final first = embedded.start();
        expect(embedded.state, SessionHostState.running);
        final stopping = embedded.stop();
        final again = embedded.start();
        expect(embedded.state, SessionHostState.running);

        await embedded.stop();
        expect(embedded.state, SessionHostState.stopped);
        await Future.wait([first, stopping, again]);
      });
    },
    timeout: const Timeout(Duration(seconds: 5)),
  );

  group(
    'SessionHostServer, connections of a host that stops or closes',
    () {
      late _EmbeddedHost host;
      late List<ServerEventTypeValue> events;

      setUp(() {
        host = _open(_EmbeddedHost());
        events = [];
        host.serverEvents.listen((event) => events.add(event.type));
      });

      test('a stop leaves alone the session of a later start', () async {
        final before = FakeTransportConnection();
        final slow = FakeTransportConnection();
        final gate = slow.firstCloseGate = Completer<void>();
        host
          ..acceptConnection(before, sessionId: 'reused')
          ..acceptConnection(slow);
        final stopping = host.stop();
        await pumpEventQueue();

        final starting = host.start();
        final after = await _accept(host, 'reused');
        gate.complete();
        await Future.wait([stopping, starting]);

        expect(before.isClosed, isTrue);
        expect(after.isClosed, isFalse);
        expect(host.sessionCount, 1);
        await host.broadcastMessage(_message());
        expect(_textsOf(after), ['y']);
      });

      test('a connection slow to close delays no other', () async {
        final slow = FakeTransportConnection();
        final gate = slow.firstCloseGate = Completer<void>();
        final other = FakeTransportConnection();
        host
          ..acceptConnection(slow)
          ..acceptConnection(other);
        var stopped = false;
        final stopping = host.stop().then((_) => stopped = true);
        await pumpEventQueue();

        expect(other.isClosed, isTrue);
        expect(stopped, isFalse);

        gate.complete();
        await stopping;
      });

      test('the end of a stop leaves alone a later one', () async {
        FakeTransportConnection acceptSlow() {
          final connection = FakeTransportConnection()
            ..firstCloseGate = Completer<void>();
          host.acceptConnection(connection);
          return connection;
        }

        final first = acceptSlow();
        final firstGate = first.firstCloseGate!;
        final firstStop = host.stop();
        await host.start();
        final second = acceptSlow();
        final secondGate = second.firstCloseGate!;
        final secondStop = host.stop();
        firstGate.complete();
        await firstStop;

        expect(host.stop(), same(secondStop));

        secondGate.complete();
        await secondStop;
      });

      test('the end of a session leaves alone a new one with its id', () async {
        final first = FakeTransportConnection();
        final second = FakeTransportConnection();
        host.acceptConnection(first, sessionId: 'reused');
        _InertSession? accepted;
        unawaited(
          host.serverEvents
              .firstWhere(
                (event) => event.type == ServerEventType.clientDisconnected,
              )
              .then(
                (_) => accepted =
                    host.acceptConnection(second, sessionId: 'reused'),
              ),
        );

        await first.peerCloses();
        await pumpEventQueue();

        expect(accepted, isNotNull);
        expect(second.isClosed, isFalse);
        expect(host.sessionCount, 1);
        await _subscribe(second);
        await host.broadcastMessage(_message());
        expect(second.sent, hasLength(1));
        expect(
          events.where((type) => type == ServerEventType.clientDisconnected),
          hasLength(1),
        );
      });

      test('a session that ends is dropped even when its events fail',
          () async {
        host.onEvent = (_) => OriginalFault().raise();
        host.acceptConnection(FakeTransportConnection())!.dispose();
        await pumpEventQueue();

        expect(host.sessionCount, 0);
        expect(events.last, ServerEventType.clientDisconnected);
      });

      test('a host that emits its own event after dispose() fails an assert',
          () async {
        await host.dispose();

        expect(
          () => host.emit(
            const ServerEvent(type: ServerEventType.error, message: 'late'),
          ),
          throwsA(
            isA<AssertionError>().having(
              (e) => e.message,
              'message',
              startsWith('[_EmbeddedHost]'),
            ),
          ),
        );
      });

      test('a stop drops a session whose events cannot be handled', () async {
        host
          ..onEvent = ((_) => OriginalFault().raise())
          ..acceptConnection(FakeTransportConnection());

        await host.stop();

        expect(host.sessionCount, 0);
      });

      for (final (name, wasRunning) in [
        ('never started', false),
        ('that runs', true),
      ]) {
        test('a connection during the dispose() of a host $name is refused',
            () async {
          if (wasRunning) {
            await host.start();
            await pumpEventQueue();
            events.clear();
          }

          final disposing = host.dispose();
          final connection = FakeTransportConnection();
          expect(host.acceptConnection(connection), isNull);
          await disposing;
          await pumpEventQueue();

          expect(connection.isClosed, isTrue);
          expect(events, [if (wasRunning) ServerEventType.stopped]);
          expect(host.state, SessionHostState.disposed);
          expect(host.sessionCount, 0);
        });
      }

      for (final (name, send) in <(String, Future<void> Function())>[
        ('broadcastMessage', () => host.broadcastMessage(_message())),
        (
          'sendMessageToClient',
          () => host.sendMessageToClient('fixed', _message()),
        ),
      ]) {
        test('a $name that ends after dispose() is silent', () async {
          final connection = FakeTransportConnection();
          host.acceptConnection(connection, sessionId: 'fixed');
          await _subscribe(connection);
          final gate = connection.gate = Completer<void>();
          final sending = send();
          await pumpEventQueue();
          expect(connection.sent, hasLength(1));

          await host.dispose();
          await pumpEventQueue();
          events.clear();
          gate.complete();

          await expectLater(sending, completes);
          await pumpEventQueue();
          expect(events, isEmpty);
        });
      }

      test('a stop that ends after dispose() is silent', () async {
        final slow = FakeTransportConnection();
        final gate = slow.firstCloseGate = Completer<void>();
        host.acceptConnection(slow);
        final stopping = host.stop();
        await host.start();

        await host.dispose();
        gate.complete();

        await expectLater(stopping, completes);
      });
    },
    timeout: const Timeout(Duration(seconds: 5)),
  );

  group(
    'SessionHostServer, dispose()',
    () {
      late _ClosingPlugin plugin;
      late _OwningHost host;
      late List<ServerEvent> events;
      late bool ended;

      setUp(() {
        plugin = _ClosingPlugin();
        host = _open(_OwningHost(plugins: [plugin]));
        events = [];
        ended = false;
        host.serverEvents.listen(events.add, onDone: () => ended = true);
      });

      int disposals() => plugin.calls.where((c) => c == 'dispose').length;

      test('reports an onStop that fails, and closes the rest', () async {
        final fault = host.stopFault = OriginalFault();
        await host.start();

        await host.dispose();
        await pumpEventQueue();

        final errors = events.where((e) => e.type.isError);
        expect(errors.single, fault.isCarried);
        expect(errors.single.message, startsWith('Failed to stop server'));
        expect(disposals(), 1);
        expect(host.disposeCalls, 1);
        expect(host.state, SessionHostState.disposed);
        expect(ended, isTrue);
      });

      test('gives every caller one future, and closes once', () async {
        await host.start();
        final gate = host.stopGate = Completer<void>();

        final first = host.dispose();
        expect(host.dispose(), same(first));
        await pumpEventQueue();
        expect(host.state, SessionHostState.stopped);

        gate.complete();
        await first;
        expect(host.dispose(), same(first));
        await pumpEventQueue();

        expect(host.stopCalls, 1);
        expect(disposals(), 1);
        expect(host.disposeCalls, 1);
      });

      test('called again by a plugin as a session closes, runs once', () async {
        await host.start();
        host.acceptConnection(FakeTransportConnection());
        Future<void>? again;
        plugin.onClosed = () => again = host.dispose();

        final disposing = host.dispose();

        expect(again, same(disposing));
        await disposing;
        expect(disposals(), 1);
        expect(host.disposeCalls, 1);
      });

      test('called by a plugin during a stop, waits for that stop', () async {
        await host.start();
        host.acceptConnection(FakeTransportConnection());
        final gate = host.stopGate = Completer<void>();
        plugin.onClosed = host.dispose;

        final stopping = host.stop();
        await pumpEventQueue();
        expect(disposals(), 0);

        gate.complete();
        await stopping;
        await host.dispose();
        expect(host.stopCalls, 1);
        expect(host.open, isEmpty);
        expect(disposals(), 1);
      });

      test('a start by a plugin during a stop waits for that stop', () async {
        await host.start();
        host.acceptConnection(FakeTransportConnection());
        late Future<bool> starting;
        plugin.onClosed = () => starting = host.start();

        await host.stop();

        expect(await starting, isTrue);
        expect(host.open, {2});
      });
    },
    timeout: const Timeout(Duration(seconds: 5)),
  );
}
