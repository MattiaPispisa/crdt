// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:greyhound_markdown_server/greyhound_markdown_server.dart';
import 'package:greyhound_worker/greyhound_worker.dart';
import 'package:test/test.dart';

import 'utils/fake_socket.dart';
import 'utils/fake_storage.dart';

const _room = 'room';

const _hello = 20;
const _welcome = 21;
const _push = 22;
const _ack = 23;
const _stateRequest = 26;
const _presence = 100;
const _presenceState = 102;

const _secret = 'hippopotamus';

const _oneChange = {
  'changes': ['c1'],
};

/// A room as the TypeScript Worker left it, with [entries] in the log.
Map<String, Object> _stored({int entries = 3, String snapshot = 'snap'}) => {
      'meta': {'seq': entries + 1, 'snapChunks': 1},
      'snap:0': snapshot,
      for (var seq = 2; seq <= entries + 1; seq += 1)
        'log:${'$seq'.padLeft(10, '0')}': 'c$seq',
    };

void main() {
  late FakeStorage storage;
  late List<String> lines;
  late WorkerRoom room;
  late DateTime now;

  void open([Map<String, Object> content = const {}]) {
    storage = FakeStorage(content);
    room = withClock(
      Clock(() => now),
      () => createRelayRoom(storage, lines.add),
    );
  }

  setUp(() {
    now = DateTime(2025);
    lines = [];
    open();
  });

  Future<void> send(
    FakeSocket socket,
    int type, [
    Map<String, Object> fields = const {},
    String documentId = _room,
  ]) {
    final frame = {'type': type, 'documentId': documentId, ...fields};
    room.message(socket, utf8.encode(jsonEncode(frame)));
    return pumpEventQueue();
  }

  Future<FakeSocket> connect(String sessionId) async {
    final socket = FakeSocket();
    room.accept(socket, sessionId, _room, null);
    await pumpEventQueue();
    return socket;
  }

  Future<FakeSocket> join(String sessionId, [String documentId = _room]) async {
    final socket = await connect(sessionId);
    final digit = sessionId.substring(sessionId.length - 1);
    await send(
      socket,
      _hello,
      {'author': '00000000-0000-4000-8000-00000000000$digit'},
      documentId,
    );
    return socket;
  }

  /// The object hibernates and wakes up with the same [sockets].
  Future<void> wake(List<FakeSocket> sockets) async {
    room = withClock(
      Clock(() => now),
      () => createRelayRoom(storage, lines.add),
    );
    await room.restore(sockets);
    for (final socket in sockets) {
      socket.sent.clear();
    }
    storage.readKeys.clear();
  }

  Map<String, dynamic> last(FakeSocket socket, int type) =>
      socket.sent.lastWhere((message) => message['type'] == type);

  group('createRelayRoom', () {
    test('serves the room of the address from the storage', () async {
      open(_stored());

      final alice = await join('s1');

      expect(last(alice, _welcome), containsPair('snapshot', 'snap'));
      expect(last(alice, _welcome), containsPair('seq', 4));
      expect(lines, isEmpty);
    });

    test('keeps another document out of the storage', () async {
      final alice = await join('s1', 'another');
      await send(alice, _push, _oneChange, 'another');

      expect(storage.content, isEmpty);
      expect(alice.sent.where((m) => m['type'] == _welcome), isEmpty);
      expect(lines, contains('Relay error: state'));
    });

    test('reads nothing on a restore, and reads on a new hello', () async {
      open(_stored());
      final alice = await join('s1');

      room = createRelayRoom(storage, lines.add);
      storage.readKeys.clear();
      await room.restore([alice]);
      await pumpEventQueue();
      expect(storage.readKeys, isEmpty);

      final bob = await join('s2');

      expect(storage.readKeys, contains('meta'));
      expect(last(bob, _welcome), containsPair('seq', 4));
    });

    test('answers with the stored state after a restore', () async {
      open(_stored(entries: 201));
      // The log is long, so this hello is asked to compact it.
      final alice = await join('s1');
      await wake([alice]);

      await send(alice, _push, {
        'changes': ['new'],
      });

      // The restored room has asked nobody yet.
      expect(last(alice, _ack), containsPair('seq', 203));
      expect(last(alice, _ack), containsPair('logLength', 202));
      expect(last(alice, _ack), containsPair('compact', true));

      await send(alice, _stateRequest);

      expect(last(alice, _welcome), containsPair('snapshot', 'snap'));
      expect(last(alice, _welcome)['changes'], hasLength(202));
    });

    test('keeps the presence over a restore', () async {
      final alice = await join('s1');
      await send(alice, _presence, {
        'state': {
          'clientId': 's1',
          'metadata': {'name': 'Ann'},
        },
      });
      await wake([alice]);

      final bob = await join('s2');

      final states = (last(bob, _presenceState)['awareness']
          as Map<String, dynamic>)['states'] as Map<String, dynamic>;
      expect(states['s1'], containsPair('metadata', {'name': 'Ann'}));
    });

    test('closes a socket silent for more than 150 seconds', () async {
      final alice = await join('s1');
      now = now.add(const Duration(seconds: 150));
      await join('s2');
      expect(alice.isClosed, isFalse);

      now = now.add(const Duration(seconds: 1));
      await join('s3');

      expect(alice.isClosed, isTrue);
    });

    test('sends a whole frame over 1 MiB to an old client', () async {
      final snapshot = 'a' * (2 * 1024 * 1024);
      open(_stored(snapshot: snapshot));

      final alice = await join('s1');

      expect(last(alice, _welcome)['snapshot'], hasLength(snapshot.length));
      expect(alice.isClosed, isFalse);
    });
  });

  group('createRelayRoom log', () {
    test('tells a broken frame without its text', () async {
      final alice = await join('s1');

      room.message(alice, utf8.encode('{"type": $_secret'));
      await pumpEventQueue();

      expect(lines, ['Relay error: data']);
    });

    test('tells a failed write without its text', () async {
      final alice = await join('s1');
      storage.beforeWrite = (_) => throw Exception(_secret);

      await send(alice, _push, _oneChange);

      expect(lines, ['Relay error: other']);
      // The session closes later: do it now, to leave no timer behind.
      room.closed(alice);
      await pumpEventQueue();
    });

    test('tells an error of the room itself', () async {
      await room.restore([FakeSocket('{$_secret')]);
      await pumpEventQueue();

      expect(lines, ['Relay error: data']);
    });

    test('is silent when clients leave or send an unknown frame', () async {
      final alice = await join('s1');
      final bob = await join('s2');

      await send(alice, 99);
      room
        ..closed(alice)
        ..closed(bob);
      await pumpEventQueue();

      expect(lines, isEmpty);
    });
  });
}
