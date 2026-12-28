// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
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

      client.refuse(
        code: Protocol.errorUnsupportedClient,
        reason: 'nope',
      );
      await Future<void>.delayed(Duration.zero);

      expect(client.isUnsupported, isTrue);
      expect(client.incompatibility?.code, Protocol.errorUnsupportedClient);
      expect(client.incompatibility?.isMissingOperationKinds, isTrue);
      expect(seen, contains(ConnectionStatus.unsupported));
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
    test('refuses a server that speaks another version', () {
      final client = _client();

      expect(
        client.refuseProtocolMismatch(Protocol.protocolVersion + 1),
        isTrue,
      );
      expect(client.incompatibility?.isProtocolVersionMismatch, isTrue);
    });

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
    for (final (code, kind) in [
      (Protocol.errorUnsupportedClient, SyncFaultKind.refusal),
      (Protocol.errorDocumentNotFound, SyncFaultKind.refusal),
      (Protocol.errorHandshakeFailed, SyncFaultKind.refusal),
      (Protocol.errorInvalidMessage, SyncFaultKind.data),
      (Protocol.errorMessageTooLarge, SyncFaultKind.data),
    ]) {
      test('$code is one ${kind.name} fault, with the message as error',
          () async {
        final client = _client();
        final faults = <SyncFault>[];
        client.faults.listen(faults.add);
        final message =
            ErrorMessage(code: code, message: 'no', documentId: 'doc');

        client.receiveError(message);
        await Future<void>.delayed(Duration.zero);

        expect(faults.single.kind, kind);
        expect(faults.single.error, same(message));
        expect(faults.single.stackTrace, isNull);
      });
    }

    test('a server of another protocol version is one refusal fault', () async {
      final client = _client();
      final faults = <SyncFault>[];
      client.faults.listen(faults.add);

      client.refuseProtocolMismatch(Protocol.protocolVersion + 1);
      await Future<void>.delayed(Duration.zero);

      expect(faults.single.kind, SyncFaultKind.refusal);
      expect(faults.single.error, same(client.incompatibility));
    });
  });

  group('CRDTSessionClient.lastFault', () {
    SyncFault fault(String reason) =>
        SyncFault(reason: reason, error: StateError(reason));

    test('is null until something fails', () {
      expect(_client().lastFault, isNull);
    });

    test('holds the fault for a listener that subscribed too late', () {
      final client = _client()..reportSyncFault(fault('first'));

      expect(client.lastFault?.reason, 'first');
    });

    test('keeps the latest one, and is never cleared', () {
      final client = _client()
        ..reportSyncFault(fault('first'))
        ..reportSyncFault(fault('second'));

      expect(client.lastFault?.reason, 'second');
    });
  });
}
