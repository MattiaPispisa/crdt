// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/relay_server.dart';
import 'package:test/test.dart';

import '../../../utils/fake_connection.dart';
import '../../../utils/original_fault.dart';
import '../../../utils/scripted_connector.dart';

void main() {
  // An unhandled error in the zone fails each of these tests.
  group('ServerAwarenessPlugin sends', () {
    late OriginalFault fault;
    late RelaySessionHost host;
    late List<ServerEvent> errors;

    setUp(() {
      fault = OriginalFault();
      host = RelaySessionHost(plugins: [ServerAwarenessPlugin()]);
      errors = [];
      host.serverEvents.where((e) => e.error != null).listen(errors.add);
    });

    tearDown(() => host.dispose());

    Future<FakeTransportConnection> join([
      FakeTransportConnection? custom,
    ]) async {
      final connection = custom ?? FakeTransportConnection();
      host.acceptConnection(connection);
      connection.receive(
        wireCodec.encode(
          RelayHelloMessage(documentId: 'doc', author: PeerId.generate()),
        )!,
      );
      await pumpEventQueue();
      return connection;
    }

    test('the state sent on a join leaves no unhandled error', () async {
      await join(FakeTransportConnection()..sendFault = fault);

      expect(errors, isNotEmpty);
      expect(errors, everyElement(fault.isCarried));
    });

    test('the answer to a query leaves no unhandled error', () async {
      final connection = await join();
      connection
        ..sendFault = fault
        ..receive(
          wireCodec.encode(const AwarenessQueryMessage(documentId: 'doc'))!,
        );
      await pumpEventQueue();

      expect(errors.single, fault.isCarried);
    });

    test('an update sent until after dispose leaves no unhandled error',
        () async {
      final connection = await join();
      final slow = FakeTransportConnection();
      await join(slow);
      final gate = slow.gate = Completer<void>();

      connection.receive(
        wireCodec.encode(
          const AwarenessUpdateMessage(
            documentId: 'doc',
            state: ClientAwareness(clientId: 'client', metadata: {}),
          ),
        )!,
      );
      await pumpEventQueue();
      await host.dispose();
      gate.complete();
      await pumpEventQueue();

      expect(errors, isEmpty);
    });
  });
}
