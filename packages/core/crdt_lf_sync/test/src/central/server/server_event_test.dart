// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/central_server.dart';
import 'package:test/test.dart';

void main() {
  group('CentralServerEventType', () {
    test('should type getter methods work correctly', () {
      expect(
        CentralServerEventType.clientDocumentStatusCreated.isStarted,
        isFalse,
      );
      expect(
        CentralServerEventType.clientDocumentStatusCreated.isStopped,
        isFalse,
      );
      expect(
        CentralServerEventType.clientDocumentStatusCreated.isClientConnected,
        isFalse,
      );
      expect(
        CentralServerEventType.clientDocumentStatusCreated.isClientHandshake,
        isFalse,
      );
      expect(
        CentralServerEventType
            .clientDocumentStatusCreated.isClientChangeApplied,
        isFalse,
      );
      expect(
        CentralServerEventType.clientDocumentStatusCreated.isClientPingRequest,
        isFalse,
      );
      expect(
        CentralServerEventType.clientDocumentStatusCreated.isClientDisconnected,
        isFalse,
      );
      expect(
        CentralServerEventType.clientDocumentStatusCreated.isClientOutOfSync,
        isFalse,
      );
      expect(
        CentralServerEventType.clientDocumentStatusCreated.isError,
        isFalse,
      );
      expect(
        CentralServerEventType.clientDocumentStatusCreated.isMessageBroadcasted,
        isFalse,
      );
      expect(
        CentralServerEventType.clientDocumentStatusCreated.isMessageSent,
        isFalse,
      );

      expect(
        CentralServerEventType
            .clientDocumentStatusCreated.isClientDocumentStatusCreated,
        isTrue,
      );

      expect(CentralServerEventType.clientOutOfSync.isClientOutOfSync, isTrue);
      expect(
        CentralServerEventType.clientOutOfSync.isClientDocumentStatusCreated,
        isFalse,
      );
      expect(CentralServerEventType.clientOutOfSync.isError, isFalse);
    });

    test('should its getters be false on the shared event types', () {
      expect(ServerEventType.started.isClientDocumentStatusCreated, isFalse);
      expect(ServerEventType.started.isClientOutOfSync, isFalse);
      expect(ServerEventType.stopped.isClientDocumentStatusCreated, isFalse);
      expect(ServerEventType.stopped.isClientOutOfSync, isFalse);
      expect(
        ServerEventType.clientConnected.isClientDocumentStatusCreated,
        isFalse,
      );
      expect(ServerEventType.clientConnected.isClientOutOfSync, isFalse);
      expect(
        ServerEventType.clientHandshake.isClientDocumentStatusCreated,
        isFalse,
      );
      expect(ServerEventType.clientHandshake.isClientOutOfSync, isFalse);
      expect(
        ServerEventType.clientChangeApplied.isClientDocumentStatusCreated,
        isFalse,
      );
      expect(ServerEventType.clientChangeApplied.isClientOutOfSync, isFalse);
    });

    test('should be accepted as the type of a ServerEvent', () {
      const event = ServerEvent(
        type: CentralServerEventType.clientOutOfSync,
        message: 'test',
      );
      final type = event.type;

      expect(type.name, 'clientOutOfSync');
      expect(type.isClientOutOfSync, isTrue);
      expect(type.isError, isFalse);
    });
  });
}
