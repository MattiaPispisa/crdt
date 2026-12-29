// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:stream_channel/stream_channel.dart';
import 'package:sync_test_infrastructure/src/socket_pipe.dart';
import 'package:test/test.dart';

void main() {
  test('sends its port, joins the clients two by two, stops on close',
      () async {
    final channel = StreamChannelController<Object?>();
    final stopped = hybridMain(channel.foreign);
    final url = 'ws://127.0.0.1:${await channel.local.stream.first}';
    final clients = [
      for (var i = 0; i < 4; i++) await WebSocket.connect(url),
    ];

    for (final (pair, code, forwarded) in [
      (clients.take(2), 4001, 4001),
      (clients.skip(2), null, 1000),
    ]) {
      final received = pair.last.toList();
      pair.first.add('hi $code');
      await pair.first.close(code);

      expect(await received, ['hi $code']);
      expect(pair.last.closeCode, forwarded);
    }

    await channel.local.sink.close();
    await stopped;
    await expectLater(
      WebSocket.connect(url),
      throwsA(isA<SocketException>()),
    );
  });
}
