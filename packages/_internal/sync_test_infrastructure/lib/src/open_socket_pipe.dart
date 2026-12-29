// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:test/test.dart';

/// Opens a WebSocket server that joins its two clients: what one sends, its
/// close included, reaches the other. Stops when the test ends.
Future<Uri> openSocketPipe() async {
  final channel = spawnHybridUri(
    'package:sync_test_infrastructure/src/socket_pipe.dart',
  );
  addTearDown(channel.sink.close);
  final port = (await channel.stream.first as num).toInt();
  return Uri.parse('ws://127.0.0.1:$port');
}
