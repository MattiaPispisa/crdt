// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:test/test.dart';

void main() {
  group('SyncFault', () {
    test('is about data unless told otherwise, and prints its kind', () {
      const data = SyncFault(reason: 'read', error: 'boom');
      const lost = SyncFault(
        reason: 'connect',
        error: 'boom',
        kind: SyncFaultKind.connection,
      );

      expect(data.kind, SyncFaultKind.data);
      expect('$data', 'SyncFault(data, read: boom)');
      expect('$lost', 'SyncFault(connection, connect: boom)');
    });
  });
}
