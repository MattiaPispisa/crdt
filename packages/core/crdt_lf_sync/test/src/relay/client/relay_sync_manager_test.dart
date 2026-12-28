// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/relay/client/relay_sync_manager.dart';
import 'package:crdt_lf_sync/src/relay/common/common.dart';
import 'package:hlc_dart/hlc_dart.dart';
import 'package:mocktail/mocktail.dart' show Fake;
import 'package:test/test.dart';

import '../../utils/mock_relay_client.dart';

class _UnencodableChange extends Fake implements Change {
  @override
  final OperationId id =
      OperationId(PeerId.generate(), HybridLogicalClock(l: 1, c: 1));

  @override
  Uint8List toBytes() => throw StateError('cannot encode');
}

void main() {
  group('RelaySyncManager', () {
    late CRDTDocument document;
    late CRDTFugueTextHandler handler;
    late MockRelayClient client;
    late RelaySyncManager manager;

    setUp(() {
      document = CRDTDocument(peerId: PeerId.generate());
      handler = CRDTFugueTextHandler(document, 'content');
      client = MockRelayClient(
        document: document,
        author: document.peerId,
      );
      manager = RelaySyncManager(document: document, client: client);
    });

    tearDown(() async {
      await manager.dispose();
      client.dispose();
      document.dispose();
    });

    RelayWelcomeMessage welcome({
      String? snapshot,
      List<String> changes = const [],
      int seq = 0,
      bool compact = false,
    }) {
      return RelayWelcomeMessage(
        documentId: document.documentId,
        sessionId: 'test-session-id',
        snapshot: snapshot,
        changes: changes,
        seq: seq,
        logLength: changes.length,
        compact: compact,
      );
    }

    /// Blobs of every change of a fresh document containing [text].
    List<String> blobsOfText(String text) {
      final peer = CRDTDocument(peerId: PeerId.generate());
      CRDTFugueTextHandler(peer, 'content').insert(0, text);
      return peer
          .exportChanges()
          .map((change) => base64Encode(change.toBytes()))
          .toList();
    }

    test('local changes are not pushed before the welcome', () async {
      handler.insert(0, 'a');
      await pumpEventQueue();

      expect(client.getSentMessagesOfType<RelayPushMessage>(), isEmpty);
      expect(manager.pendingChangesCount, 1);
    });

    test('welcome imports the room state and flushes the queue', () async {
      handler.insert(0, 'a');
      await pumpEventQueue();

      final remote = blobsOfText('bc');
      await manager.onWelcome(
        welcome(changes: remote, seq: remote.length),
      );
      await pumpEventQueue();

      // Remote state merged with the local unacked insert.
      expect(handler.value, contains('bc'));
      expect(handler.value, contains('a'));
      expect(manager.lastKnownSeq, remote.length);

      final push = client.getSentMessagesOfType<RelayPushMessage>().single;
      expect(push.changes, hasLength(1));
    });

    test('a single push is in flight until its ack', () async {
      await manager.onWelcome(welcome());

      handler.insert(0, 'a');
      await pumpEventQueue();
      handler.insert(1, 'b');
      await pumpEventQueue();

      // The second change queued behind the in-flight push.
      var pushes = client.getSentMessagesOfType<RelayPushMessage>();
      expect(pushes, hasLength(1));

      await manager.onAck(
        RelayAckMessage(
          documentId: document.documentId,
          seq: 1,
          count: 1,
          logLength: 1,
          compact: false,
        ),
      );

      pushes = client.getSentMessagesOfType<RelayPushMessage>();
      expect(pushes, hasLength(2));
      expect(pushes.last.changes, hasLength(1));
      expect(manager.pendingChangesCount, 1);
    });

    test('after a loss nothing is pushed until the welcome, then everything',
        () async {
      await manager.onWelcome(welcome());
      handler.insert(0, 'a');
      await pumpEventQueue();
      expect(client.getSentMessagesOfType<RelayPushMessage>(), hasLength(1));

      // The connection drops with the push in flight: no ack will come.
      manager.onConnectionLost();
      client.clearSentMessages();

      handler.insert(1, 'b');
      await pumpEventQueue();
      expect(client.sentMessages, isEmpty);
      expect(manager.pendingChangesCount, 2);

      await manager.onWelcome(welcome());
      final push = client.getSentMessagesOfType<RelayPushMessage>().single;
      expect(push.changes, hasLength(2));
      expect(manager.pendingChangesCount, 2);
    });

    test('rebroadcast changes are imported and re-delivery is harmless',
        () async {
      await manager.onWelcome(welcome());

      final remote = blobsOfText('hi');
      final message = RelayChangesMessage(
        documentId: document.documentId,
        changes: remote,
        seq: remote.length,
        from: 'other',
      );

      manager
        ..onChanges(message)
        ..onChanges(message);

      expect(handler.value, 'hi');
      expect(manager.lastKnownSeq, remote.length);
    });

    test('changes it cannot read are a data fault, and stay uncovered',
        () async {
      final good = blobsOfText('hi');
      await manager.onWelcome(welcome(changes: good, seq: 1));

      RelayChangesMessage changes(String blob, {required int seq}) =>
          RelayChangesMessage(
            documentId: document.documentId,
            changes: [blob],
            seq: seq,
          );
      manager
        ..onChanges(changes('bm90IGEgY2hhbmdl', seq: 2)) // "not a change"
        ..onChanges(changes(blobsOfText('yo').single, seq: 3));

      expect(client.lastFault!.kind, SyncFaultKind.data);
      expect(client.lastFault!.reason, contains('1 change blob'));
      expect(handler.value, contains('yo'));
      expect(manager.lastKnownSeq, 1);

      await manager.onAck(
        RelayAckMessage(
          documentId: document.documentId,
          seq: 4,
          count: 1,
          logLength: 4,
          compact: true,
        ),
      );

      final upload =
          client.getSentMessagesOfType<RelaySnapshotUploadMessage>().single;
      expect(upload.upToSeq, 1);
    });

    test('a compact welcome triggers a snapshot upload', () async {
      final remote = blobsOfText('hi');
      await manager.onWelcome(
        welcome(changes: remote, seq: remote.length, compact: true),
      );

      final upload =
          client.getSentMessagesOfType<RelaySnapshotUploadMessage>().single;
      expect(upload.upToSeq, remote.length);

      // The uploaded snapshot alone rebuilds the document.
      final replica = CRDTDocument(peerId: PeerId.generate());
      final replicaHandler = CRDTFugueTextHandler(replica, 'content');
      replica.import(
        snapshot: Snapshot.fromBytes(base64Decode(upload.snapshot)),
        merge: true,
        pruneHistory: false,
      );
      expect(replicaHandler.value, 'hi');
    });

    test('a compact ack never covers sequences the client has not imported',
        () async {
      final remote = blobsOfText('hi');
      await manager.onWelcome(
        welcome(changes: remote, seq: remote.length),
      );

      handler.insert(0, 'a');
      await pumpEventQueue();

      // The ack says the log reached seq 10: the sequences between the
      // welcome and this client's own push belong to another client and
      // were not rebroadcast yet.
      await manager.onAck(
        RelayAckMessage(
          documentId: document.documentId,
          seq: 10,
          count: 1,
          logLength: 10,
          compact: true,
        ),
      );

      final upload =
          client.getSentMessagesOfType<RelaySnapshotUploadMessage>().single;
      // Covering up to 10 would delete the un-imported entries: the upload
      // stops at the last contiguous imported sequence.
      expect(upload.upToSeq, remote.length);
    });

    test('a failed push returns the window to the pending state', () async {
      await manager.onWelcome(welcome());
      client.setShouldThrowOnSendMessage = true;

      handler.insert(0, 'a');
      await pumpEventQueue();
      expect(manager.pendingChangesCount, 1);

      client.setShouldThrowOnSendMessage = false;
      handler.insert(1, 'b');
      await pumpEventQueue();

      final push = client.getSentMessagesOfType<RelayPushMessage>().single;
      expect(push.changes, hasLength(2));
    });

    test('sends nothing once disposed', () async {
      handler.insert(0, 'a');
      await manager.onWelcome(welcome(seq: 1));
      await manager.dispose();
      client.clearSentMessages();

      await manager.onWelcome(welcome(seq: 1, compact: true));

      expect(manager.pendingChangesCount, 1);
      expect(client.sentMessages, isEmpty);
    });

    group('welcome reconciliation', () {
      /// A document holding [text], as a restart would restore one: every
      /// change reaches it through `importChanges`, so it is imported, never
      /// local, and `localChanges` never carries it.
      void restoreIntoDocument(String text) {
        final peer = CRDTDocument(peerId: PeerId.generate());
        CRDTFugueTextHandler(peer, 'content').insert(0, text);
        document.importChanges(peer.exportChanges());
      }

      test('pushes what the document holds and the welcome did not carry',
          () async {
        // Written offline in a previous session, read back from storage.
        restoreIntoDocument('offline');
        await pumpEventQueue();
        expect(
          manager.pendingChangesCount,
          0,
          reason: 'an imported change never reaches localChanges',
        );

        await manager.onWelcome(welcome());

        final push = client.getSentMessagesOfType<RelayPushMessage>().single;
        expect(push.changes, hasLength(document.exportChanges().length));
      });

      test('does not push back what the welcome already carried', () async {
        final remote = blobsOfText('theirs');

        await manager.onWelcome(
          welcome(changes: remote, seq: remote.length),
        );

        expect(client.getSentMessagesOfType<RelayPushMessage>(), isEmpty);
        expect(manager.pendingChangesCount, 0);
      });

      test('does not push what the welcome snapshot already covers', () async {
        final peer = CRDTDocument(peerId: PeerId.generate());
        CRDTFugueTextHandler(peer, 'content').insert(0, 'theirs');
        final snapshot = peer.takeSnapshot(pruneHistory: false);
        // The document holds the changes; the relay holds only the snapshot.
        document.importChanges(peer.exportChanges());
        await pumpEventQueue();

        await manager.onWelcome(
          welcome(snapshot: base64Encode(snapshot.toBytes()), seq: 1),
        );

        expect(client.getSentMessagesOfType<RelayPushMessage>(), isEmpty);
      });
    });

    test('requestState sends a state request', () async {
      await manager.requestState();
      expect(
        client.getSentMessagesOfType<RelayStateRequestMessage>(),
        hasLength(1),
      );
    });
  });

  group('RelaySyncManager fault reporting', () {
    test('a room state it cannot read is reported, not thrown', () async {
      final document = CRDTDocument(peerId: PeerId.generate());
      final client = MockRelayClient(
        document: document,
        author: document.peerId,
      );
      final manager = RelaySyncManager(document: document, client: client);
      addTearDown(manager.dispose);

      final faults = <SyncFault>[];
      final sub = client.faults.listen(faults.add);
      addTearDown(sub.cancel);
      CRDTFugueTextHandler(document, 'content').insert(0, 'a');
      await pumpEventQueue();

      // A relay carries opaque blobs and never checks them, so this is the
      // path that meets unreadable state most often.
      final imported = await manager.onWelcome(
        const RelayWelcomeMessage(
          documentId: 'room',
          sessionId: 's',
          snapshot: 'bm90LWEtc25hcHNob3Q=',
          changes: [],
          seq: 0,
          logLength: 0,
          compact: false,
        ),
      );

      expect(imported, isFalse);
      expect(faults.single.kind, SyncFaultKind.data);
      expect(faults.single.reason, contains('room state'));
      expect(client.sentMessages, isEmpty);
      expect(manager.pendingChangesCount, 1);
    });

    test('a snapshot it cannot take is a data fault', () async {
      final document = CRDTDocument(peerId: PeerId.generate());
      final client = MockRelayClient(
        document: document,
        author: document.peerId,
      );
      final manager = RelaySyncManager(document: document, client: client);
      addTearDown(manager.dispose);
      await manager.onWelcome(
        RelayWelcomeMessage(
          documentId: document.documentId,
          sessionId: 's',
          changes: const [],
          seq: 1,
          logLength: 1,
          compact: false,
        ),
      );

      document.dispose();
      await manager.uploadSnapshot(1);

      expect(client.lastFault!.kind, SyncFaultKind.data);
      expect(client.lastFault!.error, isA<DocumentDisposedException>());
      expect(client.lastFault!.stackTrace, isNotNull);
    });

    test('a change it cannot encode is a data fault, and stays queued',
        () async {
      final document = CRDTDocument(peerId: PeerId.generate());
      final client = MockRelayClient(
        document: document,
        author: document.peerId,
      );
      final manager = RelaySyncManager(document: document, client: client);
      addTearDown(manager.dispose);
      manager.enqueue(_UnencodableChange());

      await manager.onWelcome(
        RelayWelcomeMessage(
          documentId: document.documentId,
          sessionId: 's',
          changes: const [],
          seq: 0,
          logLength: 0,
          compact: false,
        ),
      );

      expect(client.lastFault?.kind, SyncFaultKind.data);
      expect(client.lastFault?.error, isA<StateError>());
      expect(manager.pendingChangesCount, 1);
      expect(client.sentMessages, isEmpty);
    });
  });
}
