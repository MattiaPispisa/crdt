// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:greyhound_worker/cloudflare.dart';
import 'package:greyhound_worker/greyhound_worker.dart';
import 'package:test/test.dart';

@JS('eval')
external JSObject _eval(String code);

JSObject _fakeSocket() => _eval('''
({
  sent: [], closes: [], attachment: null,
  send(data) { this.sent.push(data); },
  close(code, reason) { this.closes.push([code, reason]); },
  serializeAttachment(value) { this.attachment = value; },
  deserializeAttachment() { return this.attachment; },
})
''');

JSObject _fakeStorage() => _eval('''
(() => {
  const data = new Map();
  return {
    data,
    rolledBack: 0,
    kv: {
      get: (key) => data.get(key),
      put: (key, value) => { data.set(key, value); },
      delete: (key) => data.delete(key),
      list: ({prefix, limit}) => [...data.entries()]
        .filter(([key]) => key.startsWith(prefix))
        .sort(([a], [b]) => (a < b ? -1 : 1))
        .slice(0, limit)
        .values(),
    },
    transactionSync(body) {
      try { return body(); } catch (error) { this.rolledBack++; throw error; }
    },
  };
})()
''');

class _Room implements WorkerRoom {
  _Room(this.storage, this.logError);

  final KeyValueStorage storage;
  final LogError logError;
  final calls = <List<Object?>>[];

  @override
  Future<void> restore(List<WorkerSocket> sockets) async {
    await Future<void>.delayed(Duration.zero);
    calls.add(['restore', ...sockets]);
  }

  @override
  void accept(
    WorkerSocket socket,
    String sessionId,
    String room,
    String? address,
  ) =>
      calls.add(['accept', socket, sessionId, room, address]);

  @override
  void message(WorkerSocket socket, Uint8List bytes) =>
      calls.add(['message', socket, bytes]);

  @override
  void closed(WorkerSocket socket) => calls.add(['closed', socket]);
}

extension type _Registered(JSObject _) implements JSObject {
  external JSObject decide(
    String path,
    String? origin,
    String? upgrade,
    String? allowedOrigins,
  );
  external _JSRoom createRoom(JSObject storage);
}

extension type _JSRoom(JSObject _) implements JSObject {
  external JSPromise<JSAny?> restore(JSArray<JSObject> sockets);
  external void accept(
    JSObject socket,
    String sessionId,
    String room,
    String? address,
  );
  external void message(JSObject socket, JSUint8Array bytes);
  external void closed(JSObject socket);
}

void main() {
  late List<_Room> rooms;
  late _Registered worker;

  setUp(() {
    rooms = [];
    registerWorker((storage, logError) {
      final room = _Room(storage, logError);
      rooms.add(room);
      return room;
    });
    worker = _Registered(globalContext['greyhoundWorker']! as JSObject);
  });

  group('decide', () {
    test('returns the room of an accepted request', () {
      final outcome = worker.decide('/room/abc', null, 'websocket', null);

      expect(outcome.dartify(), {'room': 'abc'});
    });

    test('returns status and body of a refused request', () {
      final outcome = worker.decide('/nope', null, null, null);

      expect(outcome.dartify(), {'status': 404, 'body': 'not found'});
    });
  });

  group('room', () {
    test('receives every event with the same socket object', () async {
      final js = _fakeSocket();
      final room = worker.createRoom(_fakeStorage());

      await room.restore([js].toJS).toDart;
      room
        ..accept(js, 'id', 'abc', null)
        ..message(js, Uint8List.fromList([1, 2]).toJS)
        ..closed(js);

      final calls = rooms.single.calls;
      final socket = calls.first[1]! as WorkerSocket;
      expect(calls, [
        ['restore', same(socket)],
        ['accept', same(socket), 'id', 'abc', null],
        [
          'message',
          same(socket),
          [1, 2],
        ],
        ['closed', same(socket)],
      ]);
    });

    test('has one wrapper for each socket', () async {
      final room = worker.createRoom(_fakeStorage());

      await room.restore([_fakeSocket(), _fakeSocket()].toJS).toDart;

      final call = rooms.single.calls.single;
      expect(call[1], isNot(same(call[2])));
    });
  });

  group('socket', () {
    late JSObject js;
    late WorkerSocket socket;

    setUp(() {
      js = _fakeSocket();
      worker.createRoom(_fakeStorage()).closed(js);
      socket = rooms.single.calls.single[1]! as WorkerSocket;
    });

    test('sends bytes as a binary frame', () {
      socket.send(Uint8List.fromList([1, 2]));

      final sent = (js['sent']! as JSArray<JSAny>).toDart.single;
      expect(sent.instanceOfString('Uint8Array'), isTrue);
      expect((sent as JSUint8Array).toDart, [1, 2]);
    });

    test('closes with a code and a reason', () {
      socket
        ..close()
        ..close(1008, 'why');

      expect(js['closes'].dartify(), [
        [1000, ''],
        [1008, 'why'],
      ]);
    });

    test('reads and writes the attachment as a string', () {
      expect(socket.attachment, isNull);

      socket.attachment = 'saved';
      expect(socket.attachment, 'saved');
      expect((js['attachment']! as JSString).toDart, 'saved');

      socket.attachment = null;
      expect(socket.attachment, isNull);
    });

    test('reads an attachment that is not a string as absent', () {
      js['attachment'] = JSObject();

      expect(socket.attachment, isNull);
    });
  });

  group('storage', () {
    late JSObject js;
    late KeyValueStorage storage;

    setUp(() {
      js = _fakeStorage();
      worker.createRoom(js);
      storage = rooms.single.storage;
    });

    JSAny? raw(String key) =>
        (js['data']! as JSObject).callMethod('get'.toJS, key.toJS);

    test('reads a missing key as null', () {
      expect(storage.get('none'), isNull);
    });

    test('keeps a string', () {
      storage.put('a', 'text');

      expect(storage.get('a'), 'text');
      expect((raw('a')! as JSString).toDart, 'text');
    });

    test('keeps a map of numbers as a plain object', () {
      storage.put('meta', <String, num>{'seq': 2, 'snapChunks': 0});

      final object = raw('meta')! as JSObject;
      expect(object.typeofEquals('object'), isTrue);
      expect((object['seq']! as JSNumber).toDartInt, 2);
      expect(storage.get('meta'), {'seq': 2, 'snapChunks': 0});
      expect(storage.get('meta'), isA<Map<String, num>>());
    });

    test('deletes a key', () {
      storage
        ..put('a', 'text')
        ..delete('a');

      expect(storage.get('a'), isNull);
    });

    test('lists a prefix in key order, up to the limit', () {
      storage
        ..put('log:2', 'b')
        ..put('log:1', 'a')
        ..put('meta', 'm')
        ..put('log:3', 'c');

      expect(storage.list(prefix: 'log:').keys, ['log:1', 'log:2', 'log:3']);
      expect(storage.list(prefix: 'log:', limit: 2), {
        'log:1': 'a',
        'log:2': 'b',
      });
    });

    test('returns the result of a transaction', () {
      expect(storage.transaction(() => 7), 7);
    });

    test('lets the error of a transaction out, after the roll back', () {
      final error = StateError('broken');

      expect(
        () => storage.transaction<void>(() => throw error),
        throwsA(same(error)),
      );
      expect((js['rolledBack']! as JSNumber).toDartInt, 1);
    });
  });

  test('writes an error line with console.error', () {
    final console = globalContext['console']! as JSObject;
    final original = console['error'];
    final lines = <String>[];
    console['error'] = ((JSString line) => lines.add(line.toDart)).toJS;
    addTearDown(() => console['error'] = original);
    worker.createRoom(_fakeStorage());

    rooms.single.logError('fixed text');

    expect(lines, ['fixed text']);
  });
}
