// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/server/client_session.dart';
import 'package:crdt_lf_sync/src/common/server/client_session_event.dart';
import 'package:crdt_lf_sync/src/plugins/server.dart';
import 'package:crdt_lf_sync/src/relay/common/common.dart';
import 'package:crdt_lf_sync/src/relay/server/compaction.dart';
import 'package:crdt_lf_sync/src/relay/server/in_memory_relay_store.dart';
import 'package:crdt_lf_sync/src/relay/server/relay_client_session.dart';
import 'package:crdt_lf_sync/src/relay/server/relay_session_event.dart';
import 'package:crdt_lf_sync/src/relay/server/store.dart';
import 'package:test/test.dart';

import '../../utils/fake_connection.dart';
import '../../utils/null_codec.dart';
import '../../utils/original_fault.dart';
import '../../utils/scripted_connector.dart';

/// Records the plugin hooks fired by the session.
class _RecordingPlugin extends ServerSyncPlugin {
  final List<String> calls = [];

  @override
  String get name => 'recording';

  @override
  MessageCodec<Message> get messageCodec => const NullCodec();

  @override
  void onNewSession(ClientSession session) => calls.add('newSession');

  @override
  void onMessage(ClientSession session, Message message) =>
      calls.add('message:${message.type.value}');

  @override
  void onDocumentRegistered(ClientSession session, String documentId) =>
      calls.add('registered:$documentId');

  @override
  void onSessionClosed(ClientSession session) => calls.add('closed');

  @override
  void dispose() {}
}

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

  Future<void> hello({int protocolVersion = Protocol.protocolVersion}) async {
    connection.receive(
      wireCodec.encode(
        RelayHelloMessage(
          documentId: documentId,
          author: PeerId.generate(),
          protocolVersion: protocolVersion,
        ),
      )!,
    );
    await pumpEventQueue();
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
      expect(
        events.whereType<RelaySessionEventJoined>().single.documentId,
        documentId,
      );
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
      final plugin = _RecordingPlugin();
      session.dispose();
      connection = FakeTransportConnection();
      session = createSession(plugins: [plugin]);

      await hello();

      expect(
        plugin.calls,
        [
          'newSession',
          'message:${RelayMessageType.relayHello.value}',
          'registered:$documentId',
        ],
      );
    });
  });

  group('RelayClientSession push', () {
    test('persists blobs, acks and emits the pushed event', () async {
      await hello();

      connection.receive(
        wireCodec.encode(
          const RelayPushMessage(documentId: documentId, changes: ['a', 'b']),
        )!,
      );
      await pumpEventQueue();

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

      connection.receive(
        wireCodec.encode(
          const RelayPushMessage(
            documentId: documentId,
            changes: ['a', 'b', 'c', 'd', 'e', 'f'],
          ),
        )!,
      );
      await pumpEventQueue();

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

      Future<void> push() async {
        connection.receive(
          wireCodec.encode(
            const RelayPushMessage(documentId: documentId, changes: ['a']),
          )!,
        );
        await pumpEventQueue();
      }

      failing.fault = fault;
      await push();

      expect(events.last, fault.isCarried);
      expect(events.whereType<RelaySessionEventChangesPushed>(), isEmpty);
      expect(decodeSent(), [isA<RelayWelcomeMessage>()]);
      expect(connection.isConnected, isTrue);

      failing.fault = null;
      await push();
      expect(decodeSent().last, isA<RelayAckMessage>());
    });

    test('an empty push is ignored, the next one is not', () async {
      await hello();

      for (final changes in [
        <String>[],
        ['a'],
      ]) {
        connection.receive(
          wireCodec.encode(
            RelayPushMessage(documentId: documentId, changes: changes),
          )!,
        );
        await pumpEventQueue();
      }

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
    test('persists the snapshot, truncates the log and resets the limiter',
        () async {
      await hello();
      connection.receive(
        wireCodec.encode(
          const RelayPushMessage(
            documentId: documentId,
            changes: ['a', 'b', 'c', 'd', 'e', 'f'],
          ),
        )!,
      );
      await pumpEventQueue();
      // The threshold crossing above consumed the rate limiter.
      expect(
        decodeSent().whereType<RelayAckMessage>().single.compact,
        isTrue,
      );

      connection.receive(
        wireCodec.encode(
          const RelaySnapshotUploadMessage(
            documentId: documentId,
            snapshot: 'snap',
            upToSeq: 6,
          ),
        )!,
      );
      await pumpEventQueue();

      final snapshot = await store.getSnapshot(documentId);
      expect(snapshot!.blob, 'snap');
      expect(await store.logLength(documentId), 0);
      expect(
        events.whereType<RelaySessionEventSnapshotUploaded>().single.upToSeq,
        6,
      );

      // The limiter was reset: the next threshold crossing asks again
      // without waiting for the retry interval.
      connection.receive(
        wireCodec.encode(
          const RelayPushMessage(
            documentId: documentId,
            changes: ['g', 'h', 'i', 'j', 'k', 'l'],
          ),
        )!,
      );
      await pumpEventQueue();
      expect(
        decodeSent().whereType<RelayAckMessage>().last.compact,
        isTrue,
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

    Future<void> receive(Message message) async {
      connection.receive(wireCodec.encode(message)!);
      await pumpEventQueue();
    }

    /// Pushes [count] changes; whether the ack asks for a compaction.
    Future<bool> push(int count) async {
      await receive(
        RelayPushMessage(
          documentId: documentId,
          changes: List.filled(count, 'c'),
        ),
      );
      return decodeSent().whereType<RelayAckMessage>().last.compact;
    }

    Future<void> upload(int upToSeq, {String snapshot = 'snap'}) => receive(
          RelaySnapshotUploadMessage(
            documentId: documentId,
            snapshot: snapshot,
            upToSeq: upToSeq,
          ),
        );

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

      await upload(5);

      expect(unfiltered.saved.map((s) => s.upToSeq), [8]);
      expect(uploadedEvents(), [8]);
      expect(await push(1), isFalse);
      expectNoError();
    });

    test('a snapshot past the last entry changes nothing', () async {
      expect(await push(10), isTrue);

      await upload(11);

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
      connection.receive(
        wireCodec.encode(
          const RelayPushMessage(documentId: documentId, changes: ['a']),
        )!,
      );
      await pumpEventQueue();

      connection.receive(
        wireCodec.encode(
          const RelayStateRequestMessage(documentId: documentId),
        )!,
      );
      await pumpEventQueue();

      final welcomes = decodeSent().whereType<RelayWelcomeMessage>().toList();
      expect(welcomes, hasLength(2));
      expect(welcomes.last.changes, ['a']);
      expect(welcomes.last.seq, 1);
    });
  });

  group('RelayClientSession protocol guards', () {
    test('CRDT sync protocol messages are answered with an error', () async {
      connection.receive(
        wireCodec.encode(
          CentralMessage.documentStatusRequest(
            documentId: documentId,
            versionVector: null,
          ),
        )!,
      );
      await pumpEventQueue();

      final error = decodeSent().whereType<ErrorMessage>().single;
      expect(error.code, Protocol.errorInvalidMessage);
      // Answered *and* logged: the reply goes to the client, the event is the
      // only thing the relay's operator ever sees.
      expect(
        events.where((e) => e.type == SessionEventType.error),
        hasLength(1),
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

    test('a corrupted ping is reported with its cause', () async {
      connection.receive(corruptedPing);
      await pumpEventQueue();

      expect(errors().first.message, startsWith('Failed to decode message'));
      expect(errors().first.error, isA<TypeError>());
      expect(errors().first.stackTrace, isNotNull);
      expect(
        errors().map((e) => e.message),
        everyElement(isNot(contains('not supported by any plugin'))),
      );
      expect(decodeSent().whereType<ErrorMessage>(), hasLength(1));
    });

    test('an answer that cannot be sent leaves no unhandled error', () async {
      final fault = OriginalFault();
      connection
        ..sendFault = fault
        ..receive(corruptedPing);
      await pumpEventQueue();

      expect(errors().last, fault.isCarried);
      expect(connection.isClosed, isTrue);
    });

    test('ping is answered with pong', () async {
      connection.receive(
        wireCodec.encode(Message.ping(documentId: documentId, timestamp: 7))!,
      );
      await pumpEventQueue();

      final pong = decodeSent().whereType<PongMessage>().single;
      expect(pong.originalTimestamp, 7);
    });
  });
}
