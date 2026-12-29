// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:greyhound_worker/src/key_value_storage.dart';
import 'package:greyhound_worker/src/worker_socket.dart';

/// Writes one line to the log of the Worker.
typedef LogError = void Function(String line);

/// Creates the room of one Durable Object.
typedef CreateRoom = WorkerRoom Function(
  KeyValueStorage storage,
  LogError logError,
);

/// The events of one room, as its Durable Object gets them.
abstract interface class WorkerRoom {
  /// Brings back the sessions of [sockets], after the object starts.
  Future<void> restore(List<WorkerSocket> sockets);

  /// Adds a new [socket] to [room].
  ///
  /// [address] is the IP address of the client; `null` when unknown.
  void accept(
    WorkerSocket socket,
    String sessionId,
    String room,
    String? address,
  );

  /// Handles [bytes] from [socket].
  void message(WorkerSocket socket, Uint8List bytes);

  /// Removes [socket], which closed.
  void closed(WorkerSocket socket);
}
