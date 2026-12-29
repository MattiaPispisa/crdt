// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:crdt_socket_sync/src/common/server/web_socket/io_connection.dart';
import 'package:sync_test_infrastructure/io.dart';
import 'package:test/test.dart';

void main() {
  group('IoWebSocketConnection on a real socket', () {
    for (final closer in ['the server', 'the client']) {
      test('is not connected once $closer closes it', () async {
        final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => http.close(force: true));
        final upgraded = http.first.then(WebSocketTransformer.upgrade);
        final client = await WebSocket.connect(
          'ws://${http.address.host}:${http.port}',
        ).timeout(limit);
        addTearDown(client.close);
        client.listen((_) {});
        final connection = IoWebSocketConnection(
          await upgraded.timeout(limit),
        );
        addTearDown(connection.close);
        final ended = connection.incoming.drain<void>();

        expect(connection.isConnected, isTrue);

        if (closer == 'the server') {
          await connection.close().timeout(limit);
        } else {
          unawaited(client.close());
        }
        await ended.timeout(limit);

        expect(connection.isConnected, isFalse);
      });
    }
  });
}
