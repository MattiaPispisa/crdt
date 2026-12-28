// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/central_server.dart';
import 'package:test/test.dart';

void main() {
  group('ServerEvent', () {
    test('each getter is true for its own type only', () {
      final getters = <ServerEventType, bool Function(ServerEventType)>{
        ServerEventType.started: (type) => type.isStarted,
        ServerEventType.stopped: (type) => type.isStopped,
        ServerEventType.clientConnected: (type) => type.isClientConnected,
        ServerEventType.clientHandshake: (type) => type.isClientHandshake,
        ServerEventType.clientChangeApplied: (type) =>
            type.isClientChangeApplied,
        ServerEventType.clientPingRequest: (type) => type.isClientPingRequest,
        ServerEventType.clientDisconnected: (type) => type.isClientDisconnected,
        ServerEventType.error: (type) => type.isError,
        ServerEventType.messageBroadcasted: (type) => type.isMessageBroadcasted,
        ServerEventType.messageSent: (type) => type.isMessageSent,
        ServerEventType.snapshotCreated: (type) => type.isSnapshotCreated,
      };

      expect(getters.keys, ServerEventType.values);
      for (final MapEntry(key: type, value: getter) in getters.entries) {
        expect(ServerEventType.values.where(getter), [type]);
      }
    });

    test('should constructor work correctly', () {
      const event = ServerEvent(
        type: ServerEventType.started,
        message: 'test',
      );

      expect(event.type, ServerEventType.started);
      expect(event.message, 'test');
      expect(event.data, isNull);
      expect(
        event.toString(),
        'ServerEvent(type: ServerEventType.started, message: test, data: null)',
      );
    });
  });
}
