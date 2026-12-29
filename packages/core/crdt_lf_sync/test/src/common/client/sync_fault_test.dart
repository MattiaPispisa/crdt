// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:test/test.dart';

void main() {
  group('SyncFault', () {
    test('is about data unless told otherwise', () {
      const data = SyncFault(reason: 'read', error: 'boom');

      expect(data.kind, SyncFaultKind.data);
    });
  });
}
