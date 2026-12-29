// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/central_server.dart';
import 'package:test/test.dart';

void main() {
  group('CentralServerEventType', () {
    test('each getter is true for its own type only', () {
      const types = <ServerEventTypeValue>[
        ...ServerEventType.values,
        ...CentralServerEventType.values,
      ];

      expect(
        types.where((type) => type.isClientDocumentStatusCreated),
        [CentralServerEventType.clientDocumentStatusCreated],
      );
      expect(
        types.where((type) => type.isClientOutOfSync),
        [CentralServerEventType.clientOutOfSync],
      );
    });

    test('the shared getters are false on its types', () {
      for (final type in CentralServerEventType.values) {
        expect(
          [
            type.isStarted,
            type.isStopped,
            type.isClientConnected,
            type.isClientHandshake,
            type.isClientChangeApplied,
            type.isClientPingRequest,
            type.isClientDisconnected,
            type.isError,
            type.isMessageBroadcasted,
            type.isMessageSent,
            type.isSnapshotCreated,
          ],
          everyElement(isFalse),
          reason: '$type',
        );
      }
    });
  });
}
