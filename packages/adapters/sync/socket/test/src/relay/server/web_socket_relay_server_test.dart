// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:io';

import 'package:crdt_socket_sync/web_socket_relay_server.dart';
import 'package:test/test.dart';

void main() {
  test('tells where it serves once started', () async {
    final server = WebSocketRelayServer(
      serverFactory: () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    addTearDown(server.dispose);
    expect(server.host, '');
    expect(server.port, 0);
    final started = server.serverEvents.firstWhere(
      (event) => event.type == ServerEventType.started,
    );

    expect(await server.start(), isTrue);

    expect(server.host, '127.0.0.1');
    expect(
      (await started).message,
      'Relay server started on 127.0.0.1:${server.port}',
    );
  });
}
