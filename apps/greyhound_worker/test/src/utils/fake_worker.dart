// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'package:crdt_lf_sync/relay_server.dart';
import 'package:greyhound_worker/greyhound_worker.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';

import 'fake_socket.dart';

/// Calls the room like `js/worker.mjs`: the first event restores it.
class FakeWorker {
  FakeWorker(this.time, this.createRoom)
      : listed = [],
        restored = false;

  final FakeTime time;
  final HibernatingRoom Function() createRoom;

  /// What `getWebSockets()` returns.
  final List<FakeSocket> listed;
  late HibernatingRoom room;
  bool restored;

  Future<FakeSocket> connect(String sessionId, {String? address}) async {
    final socket = FakeSocket();
    await _run(null, (room) {
      listed.add(socket);
      room.accept(socket, sessionId, 'room', address);
    });
    return socket;
  }

  Future<void> send(FakeSocket socket, Message message) =>
      sendBytes(socket, utf8.encode(message.serialize()));

  /// The messages arrive before any of them is handled.
  Future<void> sendTogether(FakeSocket socket, List<Message> messages) =>
      _run(socket, (room) {
        for (final message in messages) {
          room.message(
            socket,
            Uint8List.fromList(utf8.encode(message.serialize())),
          );
        }
      });

  Future<void> sendBytes(FakeSocket socket, List<int> bytes) => _run(
        socket,
        (room) => room.message(socket, Uint8List.fromList(bytes)),
      );

  Future<void> disconnect(FakeSocket socket, {bool stillListed = false}) {
    if (!stillListed) {
      listed.remove(socket);
    }
    return _run(socket, (room) => room.closed(socket));
  }

  /// Forgets the room and, with [clear], what the sockets sent so far.
  void hibernate({bool clear = true}) {
    restored = false;
    if (clear) {
      for (final socket in listed) {
        socket.sent.clear();
      }
    }
  }

  Future<void> _run(
    FakeSocket? socket,
    void Function(HibernatingRoom room) handle,
  ) async {
    if (!restored) {
      room = time.run(createRoom);
      await time.complete(
        () => room.restore([
          ...listed,
          if (socket != null && !listed.contains(socket)) socket,
        ]),
      );
      restored = true;
    }
    time.run(() => handle(room));
    await time.flush();
  }
}
