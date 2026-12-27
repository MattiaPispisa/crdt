// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'package:crdt_socket_sync/server.dart' show InMemoryCRDTServerRegistry;
import 'package:crdt_socket_sync_dart_frog/sync.dart';
import 'package:test/test.dart';

void main() {
  test('sync.dart alone is enough to read the type of a server event',
      () async {
    final host = CentralSessionHost(
      serverRegistry: InMemoryCRDTServerRegistry(),
    );
    addTearDown(host.dispose);

    final first = host.serverEvents.first;
    await host.start();
    final event = await first;

    expect(event.type.isStarted, isTrue);
    expect(event.type.isError, isFalse);
    expect(event.type.isClientOutOfSync, isFalse);
  });
}
