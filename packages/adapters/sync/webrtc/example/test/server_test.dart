// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'package:crdt_webrtc_sync_example/server.dart';
import 'package:test/test.dart';

void main() {
  group('portFrom', () {
    test('reads the first argument, then PORT, then the default', () {
      expect(portFrom(['9001'], {'PORT': '9002'}), 9001);
      expect(portFrom([], {'PORT': '9002'}), 9002);
      expect(portFrom([], {}), defaultPort);
      expect(portFrom(['port'], {}), defaultPort);
    });
  });

  group('startServer', () {
    test('throws when the port is taken', () async {
      final server = await startServer(port: 0);
      addTearDown(server.dispose);

      await expectLater(startServer(port: server.port), throwsStateError);
    });
  });
}
