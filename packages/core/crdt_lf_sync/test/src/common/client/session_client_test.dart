// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../utils/mock_session_client.dart';

MockCRDTSessionClient _client() {
  final doc = CRDTDocument();
  return MockCRDTSessionClient(document: doc, author: doc.peerId);
}

void main() {
  group('CRDTSessionClient.refuseBuild', () {
    test('latches the reason and moves to the terminal status', () async {
      final client = _client();
      final seen = <ConnectionStatus>[];
      client.connectionStatus.listen(seen.add);
      await client.connect();

      client.refuse(
        code: Protocol.errorUnsupportedClient,
        reason: 'nope',
      );
      await pumpEventQueue();

      expect(client.isUnsupported, isTrue);
      expect(client.incompatibility?.code, Protocol.errorUnsupportedClient);
      expect(client.incompatibility?.isMissingOperationKinds, isTrue);
      // The disconnect that follows is not reported.
      expect(client.isConnected, isFalse);
      expect(
        seen,
        [ConnectionStatus.connected, ConnectionStatus.unsupported],
      );
    });

    test('keeps the first reason, and the status stays terminal', () {
      final client = _client()
        ..refuse(
          code: Protocol.errorUnsupportedProtocolVersion,
          reason: 'first',
        )
        ..refuse(code: Protocol.errorUnsupportedClient, reason: 'second');

      expect(client.incompatibility?.message, 'first');

      // A refusal is terminal: the teardown that follows it must not report
      // the client as merely disconnected.
      client.setConnectionStatus(ConnectionStatus.disconnected);
      expect(client.connectionStatusValue, ConnectionStatus.unsupported);
    });
  });

  group('CRDTSessionClient.refuseServerProtocolMismatch', () {
    test('lets a matching server through', () {
      final client = _client();

      expect(
        client.refuseProtocolMismatch(Protocol.protocolVersion),
        isFalse,
      );
      expect(client.isUnsupported, isFalse);
    });
  });

  group('CRDTSessionClient refusal faults', () {
    for (final (code, kind, status) in [
      (
        Protocol.errorUnsupportedClient,
        SyncFaultKind.refusal,
        ConnectionStatus.unsupported,
      ),
      (
        Protocol.errorDocumentNotFound,
        SyncFaultKind.refusal,
        ConnectionStatus.error,
      ),
      (
        Protocol.errorHandshakeFailed,
        SyncFaultKind.refusal,
        ConnectionStatus.error,
      ),
      (
        Protocol.errorInvalidMessage,
        SyncFaultKind.data,
        ConnectionStatus.error,
      ),
      (
        Protocol.errorMessageTooLarge,
        SyncFaultKind.data,
        ConnectionStatus.connected,
      ),
    ]) {
      test('$code is one ${kind.name} fault, and leaves it ${status.name}',
          () async {
        final client = _client();
        await client.connect();
        final faults = <SyncFault>[];
        client.faults.listen(faults.add);
        final message =
            ErrorMessage(code: code, message: 'no', documentId: 'doc');

        client.receiveError(message);
        await pumpEventQueue();

        expect(faults.single.kind, kind);
        expect(faults.single.error, same(message));
        expect(faults.single.stackTrace, isNull);
        expect(client.connectionStatusValue, status);
      });
    }

    for (final code in [
      Protocol.errorHandshakeFailed,
      Protocol.errorUnsupportedClient,
    ]) {
      test('$code frees whoever waits on the handshake', () {
        return fakeTime((time) async {
          final client = time.run(_client);
          final handshake = time.run(client.performHandshake);

          time.run(
            () => client.receiveError(
              ErrorMessage(code: code, message: 'no', documentId: 'doc'),
            ),
          );

          expect(await time.complete(() => handshake), isFalse);
          expect(time.async.elapsed, Duration.zero);
        });
      });
    }

    test('a server of another protocol version is one refusal fault', () async {
      final client = _client();
      final faults = <SyncFault>[];
      client.faults.listen(faults.add);

      expect(
        client.refuseProtocolMismatch(Protocol.protocolVersion + 1),
        isTrue,
      );
      await pumpEventQueue();

      expect(faults.single.kind, SyncFaultKind.refusal);
      expect(faults.single.error, same(client.incompatibility));
      expect(client.incompatibility?.isProtocolVersionMismatch, isTrue);
    });
  });

  group('CRDTSessionClient.lastFault', () {
    SyncFault fault(String reason) =>
        SyncFault(reason: reason, error: StateError(reason));

    test('a dispose ends the streams, and a later fault or status is kept',
        () async {
      final client = _client();
      final ended = <String>[];
      client.faults.listen(null, onDone: () => ended.add('faults'));
      client.connectionStatus.listen(null, onDone: () => ended.add('status'));

      client.dispose();
      await pumpEventQueue();
      expect(ended, unorderedEquals(['faults', 'status']));

      client
        ..reportSyncFault(fault('late'))
        ..setConnectionStatus(ConnectionStatus.error);
      expect(client.lastFault?.reason, 'late');
      expect(client.connectionStatusValue, ConnectionStatus.error);
    });

    test('is null until something fails', () {
      expect(_client().lastFault, isNull);
    });

    test('keeps the latest one, and is never cleared', () async {
      final client = _client()
        ..reportSyncFault(fault('first'))
        ..reportSyncFault(fault('second'));

      await client.connect();
      expect(client.lastFault?.reason, 'second');
      await client.disconnect();
      expect(client.lastFault?.reason, 'second');
    });
  });
}
