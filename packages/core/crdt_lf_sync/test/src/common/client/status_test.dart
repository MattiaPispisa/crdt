// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/central_client.dart';
import 'package:test/test.dart';

void main() {
  group('ConnectionStatus', () {
    test('each getter is true for its own status only', () {
      final getters = <ConnectionStatus, bool Function(ConnectionStatus)>{
        ConnectionStatus.connected: (status) => status.isConnected,
        ConnectionStatus.disconnected: (status) => status.isDisconnected,
        ConnectionStatus.connecting: (status) => status.isConnecting,
        ConnectionStatus.reconnecting: (status) => status.isReconnecting,
        ConnectionStatus.error: (status) => status.isError,
        ConnectionStatus.unsupported: (status) => status.isUnsupported,
      };

      expect(getters.keys, ConnectionStatus.values);
      for (final MapEntry(key: status, value: getter) in getters.entries) {
        expect(ConnectionStatus.values.where(getter), [status]);
      }
    });
  });
}
