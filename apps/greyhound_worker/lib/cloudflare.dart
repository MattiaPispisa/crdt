// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:greyhound_worker/greyhound_worker.dart';

@JS('console.error')
external void _consoleError(JSString line);

@JS('Array.from')
external JSArray<JSAny?> _arrayFrom(JSObject iterable);

@JS('WeakMap')
extension type _WeakMap._(JSObject _) implements JSObject {
  external _WeakMap();
  external JSBoxedDartObject? get(JSObject key);
  external void set(JSObject key, JSBoxedDartObject value);
}

extension type _JSSocket(JSObject _) implements JSObject {
  external void send(JSUint8Array data);
  external void close(int code, String reason);
  external void serializeAttachment(JSString? value);
  external JSAny? deserializeAttachment();
}

extension type _JSStorage(JSObject _) implements JSObject {
  external _JSKv get kv;
  external void transactionSync(JSFunction body);
}

extension type _JSKv(JSObject _) implements JSObject {
  external JSAny? get(String key);
  external void put(String key, JSAny value);
  external void delete(String key);
  external JSObject list(_JSListOptions options);
}

extension type _JSListOptions._(JSObject _) implements JSObject {
  external factory _JSListOptions({String prefix});
  external int? get limit;
  external set limit(int? value);
}

class _CloudflareSocket implements WorkerSocket {
  _CloudflareSocket(this._socket);

  final _JSSocket _socket;

  @override
  void send(Uint8List bytes) => _socket.send(bytes.toJS);

  @override
  void close([int code = 1000, String reason = '']) =>
      _socket.close(code, reason);

  @override
  String? get attachment {
    final value = _socket.deserializeAttachment();
    return value != null && value.typeofEquals('string')
        ? (value as JSString).toDart
        : null;
  }

  @override
  set attachment(String? value) => _socket.serializeAttachment(value?.toJS);
}

class _CloudflareStorage implements KeyValueStorage {
  _CloudflareStorage(this._storage);

  final _JSStorage _storage;

  @override
  Object? get(String key) {
    final value = _storage.kv.get(key);
    return value == null ? null : _toDart(value);
  }

  @override
  void put(String key, Object value) => _storage.kv.put(key, value.jsify()!);

  @override
  void delete(String key) => _storage.kv.delete(key);

  @override
  Map<String, Object> list({required String prefix, int? limit}) {
    final options = _JSListOptions(prefix: prefix);
    if (limit != null) {
      options.limit = limit;
    }
    final entries = _arrayFrom(_storage.kv.list(options)).toDart;
    return {
      for (final entry in entries.cast<JSArray<JSAny>>())
        (entry.toDart[0] as JSString).toDart: _toDart(entry.toDart[1]),
    };
  }

  @override
  T transaction<T>(T Function() body) {
    late T result;
    Object? error;
    StackTrace? stackTrace;
    void run() {
      try {
        result = body();
      } catch (e, s) {
        error = e;
        stackTrace = s;
        rethrow;
      }
    }

    try {
      _storage.transactionSync(run.toJS);
    } catch (_) {
      // The error that crossed JavaScript may have lost its Dart type.
      if (error != null) {
        Error.throwWithStackTrace(error!, stackTrace!);
      }
      rethrow;
    }
    return result;
  }

  static Object _toDart(JSAny value) {
    if (value.typeofEquals('string')) {
      return (value as JSString).toDart;
    }
    final map = value.dartify()! as Map<Object?, Object?>;
    return <String, num>{
      for (final entry in map.entries)
        entry.key! as String: _toNum(entry.value! as num),
    };
  }

  // Wasm reads every JavaScript number as a double.
  static num _toNum(num value) =>
      value == value.truncateToDouble() ? value.toInt() : value;
}

/// Registers on `globalThis` what `js/worker.mjs` calls.
void registerWorker(CreateRoom createRoom) {
  globalContext['greyhoundWorker'] = JSObject()
    ..['decide'] = _decide.toJS
    ..['createRoom'] = ((JSObject storage) => _bind(
          createRoom(
            _CloudflareStorage(_JSStorage(storage)),
            (line) => _consoleError(line.toJS),
          ),
        )).toJS;
}

JSObject _decide(
  String path,
  String? origin,
  String? upgrade,
  String? allowedOrigins,
) {
  final outcome = decideRequest(
    path: path,
    origin: origin,
    upgrade: upgrade,
    allowedOrigins: allowedOrigins,
  );
  return switch (outcome) {
    RoomRequest(:final room) => JSObject()..['room'] = room.toJS,
    RejectedRequest(:final status, :final body) => JSObject()
      ..['status'] = status.toJS
      ..['body'] = body.toJS,
  };
}

JSObject _bind(WorkerRoom room) {
  // One wrapper for each socket, so the room can compare them.
  final wrappers = _WeakMap();
  WorkerSocket wrap(JSObject socket) {
    final known = wrappers.get(socket);
    if (known != null) {
      return known.toDart as _CloudflareSocket;
    }
    final wrapper = _CloudflareSocket(_JSSocket(socket));
    wrappers.set(socket, wrapper.toJSBox);
    return wrapper;
  }

  return JSObject()
    ..['restore'] = ((JSArray<JSObject> sockets) => room
        .restore(sockets.toDart.map(wrap).toList())
        .then<JSAny?>((_) => null)
        .toJS).toJS
    ..['accept'] =
        (JSObject socket, String sessionId, String name, String? address) {
      room.accept(wrap(socket), sessionId, name, address);
    }.toJS
    ..['message'] = (JSObject socket, JSUint8Array bytes) {
      room.message(wrap(socket), bytes.toDart);
    }.toJS
    ..['closed'] = (JSObject socket) {
      room.closed(wrap(socket));
    }.toJS;
}
