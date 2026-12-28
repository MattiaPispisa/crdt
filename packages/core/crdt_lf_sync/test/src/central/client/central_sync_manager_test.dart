// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';
import 'package:hlc_dart/hlc_dart.dart';
import 'package:test/test.dart';

import '../../utils/mock_handler.dart';
import '../../utils/mock_operation.dart';
import '../../utils/mock_session_client.dart';

void main() {
  group('CentralSyncManager', () {
    late CRDTDocument document;
    late MockCRDTSessionClient mockClient;
    late CentralSyncManager syncManager;
    late MockHandler handler;
    late PeerId peerId;
    late List<SyncFault> faults;

    List<OperationId> changeIds() =>
        [for (final change in document.exportChanges()) change.id];

    setUp(() {
      peerId = PeerId.generate();
      document = CRDTDocument(peerId: peerId);
      handler = MockHandler(document);
      mockClient = MockCRDTSessionClient(
        document: document,
        author: peerId,
      )..clearSentMessages();
      faults = [];
      mockClient.faults.listen(faults.add);
      syncManager = CentralSyncManager(
        document: document,
        client: mockClient,
      );
    });

    tearDown(() {
      syncManager.dispose();
      mockClient.dispose();
      document.dispose();
    });

    group('Constructor', () {
      test('should initialize with document and client', () {
        expect(syncManager.document, equals(document));
        expect(syncManager.client, equals(mockClient));
      });
    });

    group('applyChange', () {
      test('should apply change to document successfully', () async {
        final operation = MockOperation(handler);
        final peer = PeerId.generate();
        final change = Change(
          id: OperationId(peer, HybridLogicalClock(l: 1, c: 1)),
          operation: operation,
          deps: {},
          author: peer,
        );

        syncManager.applyChange(change);
        await pumpEventQueue();

        expect(changeIds(), [change.id]);
        expect(mockClient.sentMessages, isEmpty);
        expect(faults, isEmpty);
      });

      test('does not request a status for a failure a resync cannot fix',
          () async {
        // Only a causal gap is worth re-serving the document for. Anything
        // else (an undecodable operation, a disposed document) fails the same
        // way on the served copy, so asking again is a loop, not a recovery.
        final operation = MockOperation(handler);
        final peer = PeerId.generate();
        final change = Change(
          id: OperationId(peer, HybridLogicalClock(l: 1, c: 1)),
          operation: operation,
          deps: {},
          author: peer,
        );

        document.dispose();

        // Reported, never thrown: this runs inside the socket's read callback,
        // where a throw reaches no `catch` and no `onError` and ends up as an
        // uncaught zone error — a crash on Flutter.
        expect(() => syncManager.applyChange(change), returnsNormally);

        await pumpEventQueue();
        expect(mockClient.sentMessages, isEmpty);
        expect(faults, hasLength(1));
        expect(faults.single.error, isA<DocumentDisposedException>());
        expect(faults.single.stackTrace, isNotNull);
      });

      test('should handle error when requesting missing changes gracefully',
          () async {
        mockClient.setShouldThrowOnSendMessage = true;

        final operation = MockOperation(handler);
        final peer = PeerId.generate();
        final nonReadyChange = Change(
          id: OperationId(peer, HybridLogicalClock(l: 2, c: 1)),
          operation: operation,
          deps: {
            OperationId(PeerId.generate(), HybridLogicalClock(l: 1, c: 1)),
          },
          author: peer,
        );

        // This should not throw even when the client throws
        expect(() => syncManager.applyChange(nonReadyChange), returnsNormally);

        // Wait for the async operation to complete
        await pumpEventQueue();

        expect(mockClient.sentMessages.length, equals(0));
      });
    });

    group('applyChanges', () {
      test('should apply multiple changes successfully', () async {
        final operation = MockOperation(handler);
        final peer1 = PeerId.generate();
        final peer2 = PeerId.generate();
        final changes = [
          Change(
            id: OperationId(peer1, HybridLogicalClock(l: 1, c: 1)),
            operation: operation,
            deps: {},
            author: peer1,
          ),
          Change(
            id: OperationId(peer2, HybridLogicalClock(l: 1, c: 2)),
            operation: operation,
            deps: {},
            author: peer2,
          ),
        ];

        syncManager.applyChanges(changes);
        await pumpEventQueue();

        expect(changeIds(), changes.map((change) => change.id));
        expect(mockClient.sentMessages, isEmpty);
        expect(faults, isEmpty);
      });

      test('should apply empty list of changes without error', () async {
        syncManager.applyChanges([]);
        await pumpEventQueue();

        expect(changeIds(), isEmpty);
        expect(mockClient.sentMessages, isEmpty);
        expect(faults, isEmpty);
      });

      test(
          'should handle mixed valid and invalid changes '
          'requesting missing data one time', () async {
        mockClient.clearSentMessages();

        final operation = MockOperation(handler);
        final peerA = PeerId.generate();
        final peerB = PeerId.generate();
        final peerC = PeerId.generate();
        final peerD = PeerId.generate();
        final validChange = Change(
          id: OperationId(peerA, HybridLogicalClock(l: 1, c: 1)),
          operation: operation,
          deps: {},
          author: peerA,
        );

        final invalidChange = Change(
          id: OperationId(peerB, HybridLogicalClock(l: 2, c: 1)),
          operation: operation,
          deps: {
            OperationId(PeerId.generate(), HybridLogicalClock(l: 1, c: 2)),
          },
          author: peerB,
        );

        final secondInvalidChange = Change(
          id: OperationId(peerC, HybridLogicalClock(l: 3, c: 1)),
          operation: operation,
          deps: {
            OperationId(PeerId.generate(), HybridLogicalClock(l: 1, c: 2)),
          },
          author: peerC,
        );

        final lastValidChange = Change(
          id: OperationId(peerD, HybridLogicalClock(l: 4, c: 1)),
          operation: operation,
          deps: {},
          author: peerD,
        );

        syncManager.applyChanges([
          validChange,
          invalidChange,
          secondInvalidChange,
          lastValidChange,
        ]);

        // Wait for async operations
        await pumpEventQueue();

        expect(changeIds(), [validChange.id, lastValidChange.id]);
        final snapshotRequests =
            mockClient.getSentMessagesOfType<DocumentStatusRequestMessage>();
        expect(snapshotRequests.length, equals(1));
        expect(faults, isEmpty);
      });
    });

    group('merge', () {
      test('should apply snapshot successfully', () async {
        final snapshot = Snapshot(
          id: 'test-snapshot',
          versionVector: VersionVector(
            {peerId: HybridLogicalClock(l: 1, c: 1)},
          ),
          data: {'test-handler': Uint8List.fromList(utf8.encode('test_state'))},
        );

        final imported = syncManager.import(
          serverVersionVector: snapshot.versionVector,
          snapshot: snapshot,
          changes: [],
        );
        await pumpEventQueue();

        expect(imported, isTrue);
        expect(document.snapshot?.id, snapshot.id);
        expect(faults, isEmpty);
      });

      test('should send local changes newer than server when client ahead',
          () async {
        mockClient.clearSentMessages();

        // Create some local changes
        final operation = MockOperation(handler);
        document
          ..createChange(operation)
          ..createChange(MockOperation(handler));

        // Wait for local changes to be processed
        await pumpEventQueue();

        final localChangesCount = mockClient.sentMessages.length;

        // Now merge with snapshot that has older version
        final olderPeerId = PeerId.generate();
        final snapshot = Snapshot(
          id: 'test-snapshot',
          versionVector: VersionVector(
            {olderPeerId: HybridLogicalClock(l: 1, c: 1)},
          ),
          data: {'test-handler': Uint8List.fromList(utf8.encode('test_state'))},
        );

        syncManager.import(
          serverVersionVector: snapshot.versionVector,
          snapshot: snapshot,
          changes: [],
        );

        // Wait for async operations
        await pumpEventQueue();

        // Should have sent local changes via merge
        expect(mockClient.sentMessages.length, greaterThan(localChangesCount));
        final changesMessages =
            mockClient.getSentMessagesOfType<ChangesMessage>();
        expect(changesMessages, isNotEmpty);
      });

      test('should not send changes if server is ahead', () async {
        mockClient.clearSentMessages();

        // Create local change
        final operation = MockOperation(handler);
        document.createChange(operation);

        // Get the current version
        final currentVV = document.getVersionVector();

        // Merge with snapshot that includes the client's change
        final snapshot = Snapshot(
          id: 'test-snapshot',
          versionVector: currentVV.mutable(),
          data: {'test-handler': Uint8List.fromList(utf8.encode('test_state'))},
        );

        // Add a newer change on the snapshot
        snapshot.versionVector.update(peerId, HybridLogicalClock(l: 10, c: 1));

        syncManager.import(
          serverVersionVector: snapshot.versionVector,
          snapshot: snapshot,
          changes: [],
        );

        // Wait for async operations
        await pumpEventQueue();

        // Should not send additional changes
        final changesMessages =
            mockClient.getSentMessagesOfType<ChangesMessage>();
        expect(changesMessages, isEmpty);
      });

      test('should handle changes from multiple peers correctly', () async {
        mockClient.clearSentMessages();

        final otherPeerId = PeerId.generate();
        final operation = MockOperation(handler);

        // Create local change
        final localChange = document.createChange(operation);

        // Merge with server changes from another peer
        final serverChange = Change(
          id: OperationId(otherPeerId, HybridLogicalClock(l: 1, c: 1)),
          operation: operation,
          deps: {},
          author: otherPeerId,
        );

        syncManager.import(
          serverVersionVector: VersionVector({otherPeerId: serverChange.hlc}),
          changes: [serverChange],
        );

        // Wait for async operations
        await pumpEventQueue();

        expect(
          changeIds(),
          unorderedEquals([localChange.id, serverChange.id]),
        );
        // The server gets back the local change, and not its own.
        final sent = mockClient.getSentMessagesOfType<ChangesMessage>().single
            as ChangesMessage;
        expect(sent.changes.map((change) => change.id), [localChange.id]);
      });

      test('should compute server version vector correctly', () async {
        mockClient.clearSentMessages();

        final otherPeerId = PeerId.generate();
        final operation = MockOperation(handler);

        // Create some local changes
        final localChanges = [
          document.createChange(operation),
          document.createChange(MockOperation(handler)),
        ];

        // Wait for local changes
        await pumpEventQueue();

        // Merge with server that has snapshot + changes
        final snapshot = Snapshot(
          id: 'test-snapshot',
          versionVector: VersionVector({
            otherPeerId: HybridLogicalClock(l: 5, c: 1),
          }),
          data: {'test-handler': Uint8List.fromList(utf8.encode('test_state'))},
        );

        final serverChange = Change(
          id: OperationId(otherPeerId, HybridLogicalClock(l: 6, c: 1)),
          operation: operation,
          deps: {},
          author: otherPeerId,
        );

        syncManager.import(
          serverVersionVector: VersionVector({otherPeerId: serverChange.hlc}),
          snapshot: snapshot,
          changes: [serverChange],
        );

        // Wait for async operations
        await pumpEventQueue();

        // The server gets back the local changes, and not its own.
        final sent = mockClient.getSentMessagesOfType<ChangesMessage>().single
            as ChangesMessage;
        expect(
          sent.changes.map((change) => change.id),
          localChanges.map((change) => change.id),
        );
      });
    });

    group('requestDocumentStatus', () {
      test('should send current version vector in request', () async {
        // Create local changes to update version
        final operation = MockOperation(handler);
        document
          ..createChange(operation)
          ..createChange(MockOperation(handler));

        await pumpEventQueue();

        mockClient.clearSentMessages();

        final currentVV = document.getVersionVector();
        await syncManager.requestDocumentStatus();

        await pumpEventQueue();

        final requestMessage =
            mockClient.sentMessages.single as DocumentStatusRequestMessage;
        expect(requestMessage.documentId, document.documentId);
        expect(
          requestMessage.versionVector?.toBytes(),
          equals(currentVV.toBytes()),
        );
      });

      test('should handle errors gracefully', () async {
        mockClient.setShouldThrowOnSendMessage = true;

        expect(() => syncManager.requestDocumentStatus(), returnsNormally);
        await pumpEventQueue();

        expect(mockClient.sentMessages.length, equals(0));
      });
    });

    group('dispose', () {
      test('should cancel local changes subscription', () async {
        syncManager.dispose();

        // Try to create a change after disposal
        mockClient.clearSentMessages();
        final operation = MockOperation(handler);
        document.createChange(operation);
        await pumpEventQueue();

        // No message should be sent since the subscription was cancelled
        expect(mockClient.sentMessages.length, equals(0));
      });

      test('should handle multiple dispose calls gracefully', () {
        syncManager.dispose();
        expect(() => syncManager.dispose(), returnsNormally);
      });
    });

    group('documentId getter', () {
      test('should return document peer ID as string', () async {
        // We can't directly test the private getter,
        // but we can verify it through
        // the messages sent which use this getter
        mockClient.clearSentMessages();
        final operation = MockOperation(handler);
        document.createChange(operation);

        // Wait for the message to be sent
        await pumpEventQueue();
        final sentMessage = mockClient.getLastSentMessage();
        expect(sentMessage!.documentId, equals(document.documentId));
      });
    });

    group('Edge cases and error scenarios', () {
      test('should handle concurrent local changes', () async {
        // One operation per change: a change takes the id of the operation it
        // carries, so reusing the instance would rebuild the same change.
        final futures = <Future<void>>[];
        for (var i = 0; i < 5; i++) {
          futures.add(
            Future<void>(() => document.createChange(MockOperation(handler))),
          );
        }

        await Future.wait(futures);

        // Wait for all async messages to be sent
        await pumpEventQueue();

        // Should have sent 5 change messages
        expect(mockClient.sentMessages.length, equals(5));
        expect(
          mockClient.sentMessages.every((msg) => msg is ChangeMessage),
          isTrue,
        );
      });

      test('should handle merge with only snapshot and no changes', () async {
        mockClient.clearSentMessages();

        final otherPeerId = PeerId.generate();
        final snapshot = Snapshot(
          id: 'test-snapshot',
          versionVector: VersionVector({
            otherPeerId: HybridLogicalClock(l: 1, c: 1),
          }),
          data: {'test-handler': Uint8List.fromList(utf8.encode('test_state'))},
        );

        final imported = syncManager.import(
          serverVersionVector: snapshot.versionVector,
          snapshot: snapshot,
        );

        // Wait for async operations
        await pumpEventQueue();

        expect(imported, isTrue);
        expect(document.snapshot?.id, snapshot.id);
        expect(mockClient.sentMessages, isEmpty);
        expect(faults, isEmpty);
      });

      test('should maintain document state consistency after errors', () async {
        final initialVersion = document.version;

        // Try to apply an invalid change
        final operation = MockOperation(handler);
        final peer = PeerId.generate();
        final invalidChange = Change(
          id: OperationId(peer, HybridLogicalClock(l: 2, c: 1)),
          operation: operation,
          deps: {
            OperationId(PeerId.generate(), HybridLogicalClock(l: 1, c: 2)),
          },
          author: peer,
        );

        syncManager.applyChange(invalidChange);

        // Document version should remain unchanged
        expect(document.version, equals(initialVersion));

        // Wait for async operations
        await pumpEventQueue();

        // Should have requested missing changes
        final request =
            mockClient.sentMessages.single as DocumentStatusRequestMessage;
        expect(request.documentId, document.documentId);
        expect(faults, isEmpty);
      });
    });
  });
}
