// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/central_client.dart';
import 'package:test/test.dart';

void main() {
  group('CentralProtocol', () {
    test('keeps the out of sync code of the wire, and it is recoverable', () {
      expect(CentralProtocol.errorOutOfSync, 'OUT_OF_SYNC');
      expect(
        SyncIncompatibility.isTerminalCode(CentralProtocol.errorOutOfSync),
        isFalse,
      );
    });

    test('retries five times, one second apart', () {
      expect(CentralProtocol.maxReconnectAttempts, 5);
      expect(CentralProtocol.reconnectInterval, const Duration(seconds: 1));
    });
  });
}
