// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

void main() {
  test('a client of the pipe reaches the other, and its close does too',
      () async {
    final url = await openSocketPipe();
    final a = WebSocketChannel.connect(url);
    await a.ready;
    final b = WebSocketChannel.connect(url);
    await b.ready;
    final received = b.stream.toList();

    a.sink.add('hi');
    await a.sink.close(4001);

    expect(await received, ['hi']);
    expect(b.closeCode, 4001);
  });
}
