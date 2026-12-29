// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_webrtc_sync/src/web_socket_connector.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';

void main() {
  runTransportConnectionConformanceTests(
    name: 'WebSocketConnection of a client',
    reportedCloseCode: 1000,
    connect: () async {
      final connector =
          WebSocketSignalingConnector('${await openSocketPipe()}');
      return (await connector.connect(), await connector.connect());
    },
  );
}
