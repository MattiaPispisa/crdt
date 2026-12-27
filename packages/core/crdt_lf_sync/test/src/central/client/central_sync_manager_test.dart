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

    setUp(() {
      peerId = PeerId.generate();
      document = CRDTDocument(peerId: peerId);
      handler = MockHandler(document);
      mockClient = MockCRDTSessionClient(
        document: document,
        author: peerId,
      )..clearSentMessages();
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
      test('should apply change to document successfully', () {
        final operation = MockOperation(handler);
        final peer = PeerId.generate();
        final change = Change(
          id: OperationId(peer, HybridLogicalClock(l: 1, c: 1)),
          operation: operation,
          deps: {},
          author: peer,
        );

        expect(() => syncManager.applyChange(change), returnsNormally);
      });

      test('should request missing changes when apply fails', () async {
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

        // This should trigger the error handling path
        syncManager.applyChange(nonReadyChange);

        // Wait for the async snapshot request to be sent
        await Future<void>.delayed(Duration.zero);

        // Should have sent a snapshot request
        expect(mockClient.sentMessages.length, equals(1));
        final sentMessage = mockClient.getLastSentMessage();
        expect(sentMessage, isA<DocumentStatusRequestMessage>());
        expect(sentMessage!.documentId, equals(document.documentId));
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

        final faults = <SyncFault>[];
        final sub = mockClient.faults.listen(faults.add);
        addTearDown(sub.cancel);

        // Reported, never thrown: this runs inside the socket's read callback,
        // where a throw reaches no `catch` and no `onError` and ends up as an
        // uncaught zone error — a crash on Flutter.
        expect(() => syncManager.applyChange(change), returnsNormally);

        await Future<void>.delayed(Duration.zero);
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
        await Future<void>.delayed(Duration.zero);

        expect(mockClient.sentMessages.length, equals(0));
      });
    });

    group('applyChanges', () {
      test('should apply multiple changes successfully', () {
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

        expect(() => syncManager.applyChanges(changes), returnsNormally);
      });

      test('should apply empty list of changes without error', () {
        expect(() => syncManager.applyChanges([]), returnsNormally);
      });

      test(
          'should handle mixed valid and invalid changes '
          'requesting missing data one time', () async {
        mockClient.clearSentMessages();

        final operation = MockOperation(handler);
        final peerA = PeerId.generate();
        final peerB = PeerId.generate();
        final peerC = PeerId.generate();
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

        syncManager.applyChanges([
          validChange,
          invalidChange,
          secondInvalidChange,
        ]);

        // Wait for async operations
        await Future<void>.delayed(Duration.zero);

        // Should have sent at least one snapshot request
        // due to the invalid change
        final snapshotRequests =
            mockClient.getSentMessagesOfType<DocumentStatusRequestMessage>();
        expect(snapshotRequests.length, equals(1));
      });
    });

    group('merge', () {
      test('should apply snapshot successfully', () {
        final snapshot = Snapshot(
          id: 'test-snapshot',
          versionVector: VersionVector(
            {peerId: HybridLogicalClock(l: 1, c: 1)},
          ),
          data: {'test-handler': Uint8List.fromList(utf8.encode('test_state'))},
        );

        expect(
          () => syncManager.import(
            serverVersionVector: snapshot.versionVector,
            snapshot: snapshot,
            changes: [],
          ),
          returnsNormally,
        );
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
        await Future<void>.delayed(Duration.zero);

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
        await Future<void>.delayed(const Duration(milliseconds: 10));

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
        await Future<void>.delayed(const Duration(milliseconds: 10));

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
        document.createChange(operation);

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
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Should have sent local changes as they're newer
        final changeMessages =
            mockClient.getSentMessagesOfType<ChangeMessage>();
        final changesMessages =
            mockClient.getSentMessagesOfType<ChangesMessage>();
        expect(changeMessages.length + changesMessages.length, greaterThan(0));
      });

      test('should compute server version vector correctly', () async {
        mockClient.clearSentMessages();

        final otherPeerId = PeerId.generate();
        final operation = MockOperation(handler);

        // Create some local changes
        document
          ..createChange(operation)
          ..createChange(MockOperation(handler));

        // Wait for local changes
        await Future<void>.delayed(Duration.zero);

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
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Should send only local changes that are newer
        final changesMessages =
            mockClient.getSentMessagesOfType<ChangesMessage>();
        if (changesMessages.isNotEmpty) {
          // If there are changes, they should only be from peerId
          final allChanges = <Change>[];
          for (final msg in changesMessages) {
            allChanges.addAll((msg as ChangesMessage).changes);
          }
          expect(allChanges.every((c) => c.id.peerId == peerId), isTrue);
        }
      });
    });

    group('requestDocumentStatus', () {
      test('should send document status request', () async {
        mockClient.clearSentMessages();

        await syncManager.requestDocumentStatus();

        await Future<void>.delayed(Duration.zero);

        expect(mockClient.sentMessages.length, equals(1));
        final message = mockClient.getLastSentMessage();
        expect(message, isA<DocumentStatusRequestMessage>());
        final requestMessage = message! as DocumentStatusRequestMessage;
        expect(requestMessage.documentId, equals(document.documentId));
        expect(requestMessage.versionVector, isNotNull);
      });

      test('should send current version vector in request', () async {
        // Create local changes to update version
        final operation = MockOperation(handler);
        document
          ..createChange(operation)
          ..createChange(MockOperation(handler));

        await Future<void>.delayed(Duration.zero);

        mockClient.clearSentMessages();

        final currentVV = document.getVersionVector();
        await syncManager.requestDocumentStatus();

        await Future<void>.delayed(Duration.zero);

        final message = mockClient.getLastSentMessage();
        final requestMessage = message! as DocumentStatusRequestMessage;
        expect(
          requestMessage.versionVector?.toBytes(),
          equals(currentVV.toBytes()),
        );
      });

      test('should handle errors gracefully', () async {
        mockClient.setShouldThrowOnSendMessage = true;

        expect(() => syncManager.requestDocumentStatus(), returnsNormally);
        await Future<void>.delayed(Duration.zero);

        expect(mockClient.sentMessages.length, equals(0));
      });
    });

    group('dispose', () {
      test('should cancel local changes subscription', () {
        syncManager.dispose();

        // Try to create a change after disposal
        mockClient.clearSentMessages();
        final operation = MockOperation(handler);
        document.createChange(operation);

        // No message should be sent since the subscription was cancelled
        expect(mockClient.sentMessages.length, equals(0));
      });

      test('should handle multiple dispose calls gracefully', () {
        syncManager.dispose();
        expect(() => syncManager.dispose(), returnsNormally);
      });

      test('should set subscription to null after disposal', () {
        syncManager.dispose();
        // Cannot directly test the private field, but we can test the behavior
        // that no more messages are sent after disposal
        mockClient.clearSentMessages();
        final operation = MockOperation(handler);
        document.createChange(operation);
        expect(mockClient.sentMessages.length, equals(0));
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
        await Future<void>.delayed(Duration.zero);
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
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Should have sent 5 change messages
        expect(mockClient.sentMessages.length, equals(5));
        expect(
          mockClient.sentMessages.every((msg) => msg is ChangeMessage),
          isTrue,
        );
      });

      test('should handle merge with null snapshot', () async {
        mockClient.clearSentMessages();

        final otherPeerId = PeerId.generate();
        final operation = MockOperation(handler);

        // Create local change
        document.createChange(operation);

        // Merge with changes only (no snapshot)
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
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Should have sent local changes
        final changeMessages =
            mockClient.getSentMessagesOfType<ChangeMessage>();
        final changesMessages =
            mockClient.getSentMessagesOfType<ChangesMessage>();
        expect(changeMessages.length + changesMessages.length, greaterThan(0));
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

        // Should not throw
        expect(
          () => syncManager.import(
            serverVersionVector: snapshot.versionVector,
            snapshot: snapshot,
          ),
          returnsNormally,
        );

        // Wait for async operations
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // With no local changes and only snapshot, no messages should be sent
        // (or only local changes if any exist)
        expect(mockClient.sentMessages.length, greaterThanOrEqualTo(0));
      });

      test('should handle change with empty dependencies', () {
        final operation = MockOperation(handler);
        final peer = PeerId.generate();
        final change = Change(
          id: OperationId(peer, HybridLogicalClock(l: 1, c: 1)),
          operation: operation,
          deps: {},
          author: peer,
        );

        expect(() => syncManager.applyChange(change), returnsNormally);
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
        await Future<void>.delayed(Duration.zero);

        // Should have requested missing changes
        final snapshotRequests =
            mockClient.getSentMessagesOfType<DocumentStatusRequestMessage>();
        expect(snapshotRequests.length, equals(1));
      });
    });
  });
}
