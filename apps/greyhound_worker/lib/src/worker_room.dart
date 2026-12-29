// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:greyhound_worker/src/key_value_storage.dart';
import 'package:greyhound_worker/src/worker_socket.dart';

typedef LogError = void Function(String line);

typedef CreateRoom = WorkerRoom Function(
  KeyValueStorage storage,
  LogError logError,
);

abstract interface class WorkerRoom {
  Future<void> restore(List<WorkerSocket> sockets);

  void accept(
    WorkerSocket socket,
    String sessionId,
    String room,
    String? address,
  );

  void message(WorkerSocket socket, Uint8List bytes);

  void closed(WorkerSocket socket);
}
