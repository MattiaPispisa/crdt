// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';
import 'package:crdt_lf_sync/src/plugins/server.dart';
import 'package:crdt_lf_sync/src/relay/common/common.dart';
import 'package:crdt_lf_sync/src/relay/server/compaction.dart';
import 'package:crdt_lf_sync/src/relay/server/in_memory_relay_store.dart';
import 'package:crdt_lf_sync/src/relay/server/relay_client_session.dart';
import 'package:crdt_lf_sync/src/relay/server/relay_session_event.dart';
import 'package:crdt_lf_sync/src/relay/server/store.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../utils/fake_connection.dart';
import '../../utils/original_fault.dart';
import '../../utils/scripted_connector.dart';
import '../../utils/server_plugin.dart';
import '../../utils/slow_calls.dart';
import '../../utils/slow_store.dart';

/// A store that saves every snapshot it gets, as a user's own store may do.
class _TestStore implements RelayStore {
  final InMemoryRelayStore _log = InMemoryRelayStore();

  final List<RelaySnapshotRecord> saved = [];

  /// When set, every append fails with it.
  OriginalFault? fault;

  @override
  Future<int> append(String roomId, List<String> blobs) => switch (fault) {
        null => _log.append(roomId, blobs),
        final fault => Future.error(fault.error, fault.stackTrace),
      };

  @override
  Future<List<RelayLogEntry>> readLog(String roomId, {int afterSeq = 0}) =>
      _log.readLog(roomId, afterSeq: afterSeq);

  @override
  Future<int> logLength(String roomId) => _log.logLength(roomId);

  @override
  Future<int> lastSeq(String roomId) => _log.lastSeq(roomId);

  @override
  Future<RelaySnapshotRecord?> getSnapshot(String roomId) async =>
      saved.isEmpty ? null : saved.last;

  @override
  Future<void> saveSnapshot(
    String roomId,
    RelaySnapshotRecord snapshot,
  ) async =>
      saved.add(snapshot);

  @override
  Future<Set<String>> get roomIds => _log.roomIds;

  @override
  Future<void> deleteRoom(String roomId) => _log.deleteRoom(roomId);
}

void main() {
  const documentId = 'room-1';

  late RelayStore store;
  late RelayCompactionCoordinator compaction;
  late FakeTransportConnection connection;
  late RelayClientSession session;
  late List<SessionEvent> events;

  RelayClientSession createSession({List<ServerSyncPlugin>? plugins}) {
    return RelayClientSession(
      id: 'session-1',
      connection: connection,
      store: store,
      compaction: compaction,
      plugins: plugins ?? const [],
    );
  }

  setUp(() {
    store = InMemoryRelayStore();
    compaction = RelayCompactionCoordinator(logCompactThreshold: 5);
    connection = FakeTransportConnection();
    session = createSession();
    events = [];
    session.events.listen(events.add);
  });

  tearDown(() => session.dispose());

  List<Message> decodeSent() =>
      connection.sent.map(wireCodec.decode).whereType<Message>().toList();

  void deliver(Message message) =>
      connection.receive(wireCodec.encode(message)!);

  /// Delivers [message], and waits for the frame that answers it.
  Future<void> answered(Message message) {
    final answer = connection.sends.first;
    deliver(message);
    return answer;
  }

  /// The next event of type [E].
  Future<SessionEvent> next<E extends SessionEvent>() =>
      session.events.firstWhere((event) => event is E);

  /// Joins the room, or gets refused.
  Future<void> hello({int protocolVersion = Protocol.protocolVersion}) async {
    final done = session.events.firstWhere(
      (event) =>
          event is RelaySessionEventJoined ||
          event.type == SessionEventType.disconnected,
    );
    connection.receive(
      wireCodec.encode(
        RelayHelloMessage(
          documentId: documentId,
          author: PeerId.generate(),
          protocolVersion: protocolVersion,
        ),
      )!,
    );
    await done;
  }

  group('RelayClientSession join', () {
    test('hello on an empty room answers an empty welcome', () async {
      await hello();

      final welcome = decodeSent().whereType<RelayWelcomeMessage>().single;
      expect(welcome.sessionId, 'session-1');
      expect(welcome.snapshot, isNull);
      expect(welcome.changes, isEmpty);
      expect(welcome.seq, 0);
      expect(welcome.logLength, 0);
      expect(welcome.compact, isFalse);

      expect(session.isSubscribedTo(documentId), isTrue);
      final joined = events.whereType<RelaySessionEventJoined>().single;
      expect(joined.documentId, documentId);
      expect(session.clientAuthor, joined.author);
    });

    test('refuses a client that speaks another protocol version', () async {
      await hello(protocolVersion: Protocol.protocolVersion + 1);

      final errors = decodeSent().whereType<ErrorMessage>().toList();
      expect(errors, hasLength(1));
      expect(errors.single.code, Protocol.errorUnsupportedProtocolVersion);
      // Refused before the room state is served.
      expect(decodeSent().whereType<RelayWelcomeMessage>(), isEmpty);
      expect(session.isSubscribedTo(documentId), isFalse);
      expect(connection.isConnected, isFalse);
    });

    test('hello on a room with state serves snapshot plus newer log', () async {
      await store.append(documentId, ['a', 'b', 'c']);
      await store.saveSnapshot(
        documentId,
        const RelaySnapshotRecord(blob: 'snap', upToSeq: 2),
      );

      await hello();

      final welcome = decodeSent().whereType<RelayWelcomeMessage>().single;
      expect(welcome.snapshot, 'snap');
      expect(welcome.changes, ['c']);
      expect(welcome.seq, 3);
      expect(welcome.logLength, 1);
    });

    test('a room past the log threshold asks one client to compact', () async {
      await store.append(documentId, List.filled(6, 'c'));

      await hello();
      await hello();

      expect(
        decodeSent().whereType<RelayWelcomeMessage>().map((w) => w.compact),
        [true, false],
      );
    });

    final beforeJoin = {
      'a push': const RelayPushMessage(documentId: documentId, changes: ['b']),
      'a snapshot upload': const RelaySnapshotUploadMessage(
        documentId: documentId,
        snapshot: 'snap',
        upToSeq: 1,
      ),
      'a state request': const RelayStateRequestMessage(documentId: documentId),
    };
    for (final MapEntry(key: name, value: message) in beforeJoin.entries) {
      test('$name before the hello is rejected', () async {
        await store.append(documentId, ['a']);

        connection.receive(wireCodec.encode(message)!);
        await pumpEventQueue();

        expect(
          events.single,
          isA<SessionEventGeneric>()
              .having((e) => e.type, 'type', SessionEventType.error)
              .having((e) => e.message, 'message', contains('did not join')),
        );
        expect(decodeSent(), isEmpty);
        expect(await store.logLength(documentId), 1);
        expect(await store.getSnapshot(documentId), isNull);
      });
    }

    test('hello fires plugin hooks in order', () async {
      final plugin = TestServerPlugin('log');
      session.dispose();
      connection = FakeTransportConnection();
      session = createSession(plugins: [plugin]);

      await hello();

      expect(
        plugin.calls,
        ['onNewSession', 'onMessage', 'onDocumentRegistered'],
      );
    });
  });

  test('a session that ends as a hello arrives does not join', () async {
    final plugin = TestServerPlugin('log');
    session.dispose();
    connection = FakeTransportConnection(sync: true);
    session = createSession(plugins: [plugin]);
    session.events.listen(events.add);

    connection.receive(
      wireCodec.encode(
        RelayHelloMessage(documentId: documentId, author: PeerId.generate()),
      )!,
    );
    await session.close();
    await pumpEventQueue();

    expect(plugin.calls, ['onNewSession', 'onMessage', 'onSessionClosed']);
    expect(session.isSubscribedTo(documentId), isFalse);
    expect(events.whereType<RelaySessionEventJoined>(), isEmpty);
    expect(connection.sent, isEmpty);
  });

  group('RelayClientSession push', () {
    test('persists blobs, acks and emits the pushed event', () async {
      await hello();

      await answered(
        const RelayPushMessage(documentId: documentId, changes: ['a', 'b']),
      );

      final ack = decodeSent().whereType<RelayAckMessage>().single;
      expect(ack.seq, 2);
      expect(ack.count, 2);
      expect(ack.logLength, 2);
      expect(ack.compact, isFalse);

      final log = await store.readLog(documentId);
      expect(log.map((e) => e.blob), ['a', 'b']);

      final pushed = events.whereType<RelaySessionEventChangesPushed>().single;
      expect(pushed.changes, ['a', 'b']);
      expect(pushed.seq, 2);
    });

    test('asks for compaction past the log threshold', () async {
      await hello();

      await answered(
        const RelayPushMessage(
          documentId: documentId,
          changes: ['a', 'b', 'c', 'd', 'e', 'f'],
        ),
      );

      final ack = decodeSent().whereType<RelayAckMessage>().single;
      expect(ack.logLength, 6);
      expect(ack.compact, isTrue);
    });

    test('one the store cannot append is an error event, with no ack',
        () async {
      final failing = _TestStore();
      final fault = OriginalFault();
      session.dispose();
      store = failing;
      connection = FakeTransportConnection();
      session = createSession();
      events = [];
      session.events.listen(events.add);
      await hello();

      const push = RelayPushMessage(documentId: documentId, changes: ['a']);

      failing.fault = fault;
      final failed = session.events.firstWhere(
        (event) => event.type == SessionEventType.error,
      );
      deliver(push);
      await failed;
      await pumpEventQueue();

      expect(events.last, fault.isCarried);
      expect(events.whereType<RelaySessionEventChangesPushed>(), isEmpty);
      expect(decodeSent(), [isA<RelayWelcomeMessage>()]);
      expect(connection.isConnected, isTrue);

      failing.fault = null;
      await answered(push);
      expect(decodeSent().last, isA<RelayAckMessage>());
    });

    test('an empty push is ignored, the next one is not', () async {
      await hello();

      deliver(const RelayPushMessage(documentId: documentId, changes: []));
      await answered(
        const RelayPushMessage(documentId: documentId, changes: ['a']),
      );

      final ack = decodeSent().whereType<RelayAckMessage>().single;
      expect(ack.seq, 1);
      expect(ack.count, 1);
      expect(
        events.whereType<RelaySessionEventChangesPushed>().single.changes,
        ['a'],
      );
    });
  });

  group('RelayClientSession snapshot upload', () {
    const sixChanges = RelayPushMessage(
      documentId: documentId,
      changes: ['a', 'b', 'c', 'd', 'e', 'f'],
    );

    /// Joins, pushes six changes, and uploads a snapshot that covers them.
    Future<void> compact() async {
      await hello();
      await answered(sixChanges);
      final uploaded = next<RelaySessionEventSnapshotUploaded>();
      deliver(
        const RelaySnapshotUploadMessage(
          documentId: documentId,
          snapshot: 'snap',
          upToSeq: 6,
        ),
      );
      await uploaded;
    }

    test('persists the snapshot and truncates the log', () async {
      await compact();

      final snapshot = await store.getSnapshot(documentId);
      expect(snapshot!.blob, 'snap');
      expect(await store.logLength(documentId), 0);
      expect(
        events.whereType<RelaySessionEventSnapshotUploaded>().single.upToSeq,
        6,
      );
    });

    test('lets the room be asked to compact again at once', () async {
      await compact();

      await answered(sixChanges);

      expect(
        decodeSent().whereType<RelayAckMessage>().map((ack) => ack.compact),
        [true, true],
      );
    });
  });

  group('RelayClientSession discarded snapshot upload', () {
    late _TestStore unfiltered;

    setUp(() async {
      session.dispose();
      unfiltered = _TestStore();
      store = unfiltered;
      connection = FakeTransportConnection();
      session = createSession();
      events = [];
      session.events.listen(events.add);
      await hello();
    });

    /// Pushes [count] changes; whether the ack asks for a compaction.
    Future<bool> push(int count) async {
      await answered(
        RelayPushMessage(
          documentId: documentId,
          changes: List.filled(count, 'c'),
        ),
      );
      return decodeSent().whereType<RelayAckMessage>().last.compact;
    }

    RelaySnapshotUploadMessage snapshotUpTo(
      int upToSeq, {
      String snapshot = 'snap',
    }) =>
        RelaySnapshotUploadMessage(
          documentId: documentId,
          snapshot: snapshot,
          upToSeq: upToSeq,
        );

    Future<void> upload(int upToSeq, {String snapshot = 'snap'}) {
      final uploaded = next<RelaySessionEventSnapshotUploaded>();
      deliver(snapshotUpTo(upToSeq, snapshot: snapshot));
      return uploaded;
    }

    Future<void> discardedUpload(int upToSeq) {
      deliver(snapshotUpTo(upToSeq));
      return pumpEventQueue();
    }

    Iterable<int> uploadedEvents() => events
        .whereType<RelaySessionEventSnapshotUploaded>()
        .map((e) => e.upToSeq);

    void expectNoError() {
      expect(events.where((e) => e.type == SessionEventType.error), isEmpty);
      expect(decodeSent().whereType<ErrorMessage>(), isEmpty);
    }

    test('an older snapshot changes nothing', () async {
      await push(10);
      await upload(8);
      // Asks again: the wait between two requests starts here.
      expect(await push(1), isTrue);

      await discardedUpload(5);

      expect(unfiltered.saved.map((s) => s.upToSeq), [8]);
      expect(uploadedEvents(), [8]);
      expect(await push(1), isFalse);
      expectNoError();
    });

    test('a snapshot past the last entry changes nothing', () async {
      expect(await push(10), isTrue);

      await discardedUpload(11);

      expect(unfiltered.saved, isEmpty);
      expect(uploadedEvents(), isEmpty);
      expect(await push(1), isFalse);
      expectNoError();
    });

    test('a snapshot with the same upToSeq is saved', () async {
      await push(10);
      await upload(8, snapshot: 'first');

      await upload(8, snapshot: 'second');

      expect(unfiltered.saved.map((s) => s.blob), ['first', 'second']);
      expect(uploadedEvents(), [8, 8]);
    });
  });

  group('RelayClientSession state request', () {
    test('answers with the current room state', () async {
      await hello();
      await answered(
        const RelayPushMessage(documentId: documentId, changes: ['a']),
      );

      await answered(const RelayStateRequestMessage(documentId: documentId));

      final welcomes = decodeSent().whereType<RelayWelcomeMessage>().toList();
      expect(welcomes, hasLength(2));
      expect(welcomes.last.changes, ['a']);
      expect(welcomes.last.seq, 1);
    });
  });

  group('RelayClientSession, with a store that takes time,', () {
    const push = RelayPushMessage(documentId: documentId, changes: ['a', 'b']);
    const closeDelay = Duration(seconds: 10);

    late SlowStore slow;
    late FakeTime time;
    late bool ended;

    /// A test in simulated time, on a session that joined an empty room.
    void slowTest(String description, Future<void> Function() body) {
      test(description, () {
        return fakeTime((fakeTime) async {
          time = fakeTime;
          session.dispose();
          store = slow = SlowStore();
          connection = FakeTransportConnection();
          events = [];
          ended = false;
          session = time.run(createSession);
          time.run(
            () => session.events.listen(events.add, onDone: () => ended = true),
          );
          await time.complete(hello);
          connection.sent.clear();
          events.clear();

          await body();

          time.run(session.dispose);
          await time.flush();
          expect(time.async.pendingTimers, isEmpty);
        });
      });
    }

    Future<void> receive(Message message) {
      time.run(() => connection.receive(wireCodec.encode(message)!));
      return time.flush();
    }

    /// Holds up the answer of the next [call].
    Completer<void> holdUp(StoreCall call) {
      final gate = Completer<void>();
      SlowCalls.once(slow.after, call, () => gate.future);
      return gate;
    }

    Iterable<SessionEvent> errors() =>
        events.where((e) => e.type == SessionEventType.error);

    final ends = <String, void Function()>{
      'closed': () => session.close(),
      'disposed': () => session.dispose(),
    };
    for (final MapEntry(key: name, value: end) in ends.entries) {
      slowTest('a push saved once the session is $name has its event',
          () async {
        final gate = holdUp(StoreCall.append);
        await receive(push);
        time.run(end);
        await time.flush();
        expect(ended, isFalse);

        time.run(gate.complete);
        await time.flush();

        final pushed =
            events.whereType<RelaySessionEventChangesPushed>().single;
        expect(pushed.changes, ['a', 'b']);
        expect(pushed.seq, 2);
        expect(errors(), isEmpty);
      });
    }

    slowTest('the events of a disposed session end with its last push',
        () async {
      final gates = <Completer<void>>[];
      for (var i = 0; i < 2; i++) {
        gates.add(holdUp(StoreCall.append));
        await receive(push);
      }
      time.run(session.dispose);

      for (final (i, gate) in gates.indexed) {
        await time.flush();
        expect(ended, isFalse);
        time.run(gate.complete);
        await time.flush();
        expect(
          events.whereType<RelaySessionEventChangesPushed>(),
          hasLength(i + 1),
        );
      }
      expect(ended, isTrue);
    });

    slowTest('a push whose ack cannot be sent has its event', () async {
      connection.sendFault = OriginalFault();

      await receive(push);

      expect(
        events.whereType<RelaySessionEventChangesPushed>().single.seq,
        2,
      );
      expect(connection.isClosed, isTrue);
    });

    slowTest(
        'a push that is not saved once the session is disposed is an error',
        () async {
      final fault = OriginalFault();
      final gate = Completer<void>();
      slow.before[StoreCall.append] = () => gate.future.then((_) {
            fault.raise();
          });
      await receive(push);
      time
        ..run(session.dispose)
        ..run(gate.complete);
      await time.flush();

      expect(errors().single, fault.isCarried);
      expect(ended, isTrue);
    });

    const stateRequest = RelayStateRequestMessage(documentId: documentId);
    final failures = <String, (Message, StoreCall)>{
      'a push the store cannot append': (push, StoreCall.append),
      'a push with no log length': (push, StoreCall.logLength),
      'a state with no snapshot read': (stateRequest, StoreCall.getSnapshot),
      'a state with no log read': (stateRequest, StoreCall.readLog),
      'a hello with no log read': (
        RelayHelloMessage(
          documentId: documentId,
          author: PeerId.generate(),
        ),
        StoreCall.readLog,
      ),
    };
    for (final MapEntry(key: name, value: (message, call))
        in failures.entries) {
      slowTest('$name is an error at once, and closes 10 seconds later',
          () async {
        final fault = OriginalFault();
        SlowCalls.once(slow.before, call, fault.raise);

        await receive(message);

        expect(errors().single, fault.isCarried);
        expect(errors().single.message, startsWith('Failed to handle message'));
        expect(events.whereType<RelaySessionEventJoined>(), isEmpty);
        expect(connection.sent, isEmpty);

        await time.elapse(closeDelay - const Duration(seconds: 1));
        expect(connection.isConnected, isTrue);
        await receive(push);
        expect(decodeSent().single, isA<RelayAckMessage>());

        await time.elapse(const Duration(seconds: 1));
        expect(connection.isClosed, isTrue);
        expect(errors(), hasLength(1));
        expect(events.last.message, contains('store'));
      });
    }

    slowTest('a second failure does not delay the close', () async {
      slow.before[StoreCall.append] = OriginalFault().raise;
      await receive(push);
      await time.elapse(closeDelay ~/ 2);

      await receive(push);
      expect(errors(), hasLength(2));

      await time.elapse(closeDelay ~/ 2);
      expect(connection.isClosed, isTrue);
    });

    slowTest('a session that ends first leaves no close behind', () async {
      slow.before[StoreCall.append] = OriginalFault().raise;
      await receive(push);
      expect(time.async.pendingTimers, hasLength(2));

      await time.complete(session.close);

      expect(time.async.pendingTimers, isEmpty);
    });

    Future<void> saveSnapshot(int upToSeq) => slow.saveSnapshot(
          documentId,
          RelaySnapshotRecord(blob: 'snap$upToSeq', upToSeq: upToSeq),
        );

    final meanwhile = <String, (Future<void> Function(), StoreCall, Object)>{
      'a snapshot of the whole log': (
        () => saveSnapshot(3),
        StoreCall.getSnapshot,
        ('snap3', <String>[], 3),
      ),
      'a snapshot of part of the log': (
        () => saveSnapshot(2),
        StoreCall.getSnapshot,
        ('snap2', ['c'], 3),
      ),
      'two snapshots': (
        () async {
          await saveSnapshot(1);
          SlowCalls.once(
            slow.after,
            StoreCall.readLog,
            () => saveSnapshot(3),
          );
        },
        StoreCall.getSnapshot,
        ('snap3', <String>[], 3),
      ),
      'an append': (
        () => slow.append(documentId, ['d']),
        StoreCall.readLog,
        (null, ['a', 'b', 'c'], 3),
      ),
    };
    for (final MapEntry(key: name, value: (action, call, state))
        in meanwhile.entries) {
      slowTest('a state is whole when $name lands meanwhile', () async {
        await time.complete(() => slow.append(documentId, ['a', 'b', 'c']));
        SlowCalls.once(slow.after, call, action);

        await receive(stateRequest);

        final welcome = decodeSent().single as RelayWelcomeMessage;
        final (snapshot, changes, seq) = state as (String?, List<String>, int);
        expect(welcome.snapshot, snapshot);
        expect(welcome.changes, changes);
        expect(welcome.seq, seq);
        expect(welcome.logLength, changes.length);
      });
    }

    for (final MapEntry(key: name, value: request) in <String, Message>{
      'a hello': RelayHelloMessage(
        documentId: documentId,
        author: PeerId.generate(),
      ),
      'a state request': stateRequest,
    }.entries) {
      slowTest('$name stops when its session ends in the log read', () async {
        await time.complete(
          () => slow.append(documentId, List.filled(6, 'c')),
        );
        final gate = holdUp(StoreCall.readLog);
        await receive(request);
        await time.complete(session.close);
        events.clear();

        time.run(gate.complete);
        await time.flush();

        expect(events, isEmpty);
        expect(connection.sent, isEmpty);
        expect(compaction.shouldCompact(documentId, 6), isTrue);
      });
    }

    slowTest('an upload the store discards changes nothing', () async {
      Future<bool> crossThreshold() async {
        await receive(
          RelayPushMessage(
            documentId: documentId,
            changes: List.filled(6, 'c'),
          ),
        );
        return (decodeSent().last as RelayAckMessage).compact;
      }

      expect(await crossThreshold(), isTrue);
      SlowCalls.once(
        slow.before,
        StoreCall.saveSnapshot,
        () => saveSnapshot(5),
      );

      await receive(
        const RelaySnapshotUploadMessage(
          documentId: documentId,
          snapshot: 'late',
          upToSeq: 4,
        ),
      );

      expect((await slow.getSnapshot(documentId))!.blob, 'snap5');
      expect(events.whereType<RelaySessionEventSnapshotUploaded>(), isEmpty);
      expect(errors(), isEmpty);
      expect(await crossThreshold(), isFalse);
    });
  });

  group('RelayClientSession protocol guards', () {
    test('CRDT sync protocol messages are answered with an error', () async {
      await answered(
        CentralMessage.documentStatusRequest(
          documentId: documentId,
          versionVector: null,
        ),
      );
      await pumpEventQueue();

      final error = decodeSent().whereType<ErrorMessage>().single;
      expect(error.code, Protocol.errorInvalidMessage);
      expect(error.message, contains('Connect with a relay client'));
      // Answered *and* logged: the reply goes to the client, the event is the
      // only thing the relay's operator ever sees.
      expect(
        events.singleWhere((e) => e.type == SessionEventType.error).message,
        contains('central sync'),
      );
    });

    /// A ping with no timestamp: its codec throws.
    final corruptedPing = utf8.encode(
      jsonEncode({'type': MessageType.ping.value, 'documentId': documentId}),
    );

    List<SessionEventGeneric> errors() => events
        .whereType<SessionEventGeneric>()
        .where((e) => e.type == SessionEventType.error)
        .toList();

    for (final type in MessageType.values) {
      test('a corrupted ${type.name} is one event, with its cause', () async {
        final answered = connection.sends.first;
        connection.receive(utf8.encode(jsonEncode({'type': type.value})));
        await answered;
        // Nothing else follows.
        await pumpEventQueue();

        expect(
          errors().single.message,
          startsWith('Failed to decode message'),
        );
        expect(errors().single.error, isA<TypeError>());
        expect(errors().single.stackTrace, isNotNull);
        final answer = decodeSent().single as ErrorMessage;
        expect(answer.code, Protocol.errorInvalidMessage);
        expect(answer.message, 'This frame could not be read.');
      });
    }

    test('a frame below the relay range is refused, the first one is not',
        () async {
      final answers = connection.sends.take(2).drain<void>();
      for (final type in [19, 20]) {
        connection.receive(utf8.encode(jsonEncode({'type': type})));
      }
      await answers;

      expect(decodeSent().cast<ErrorMessage>().map((e) => e.message), [
        contains('Connect with a relay client'),
        'This frame could not be read.',
      ]);
    });

    test('an answer that cannot be sent leaves no unhandled error', () async {
      final fault = OriginalFault();
      final ended = session.events.firstWhere(
        (event) => event.type == SessionEventType.disconnected,
      );
      connection
        ..sendFault = fault
        ..receive(corruptedPing);
      await ended;
      await pumpEventQueue();

      expect(errors().last, fault.isCarried);
      expect(connection.isClosed, isTrue);
    });

    test('ping is answered with pong', () async {
      await answered(Message.ping(documentId: documentId, timestamp: 7));

      final pong = decodeSent().whereType<PongMessage>().single;
      expect(pong.originalTimestamp, 7);
    });
  });
}
