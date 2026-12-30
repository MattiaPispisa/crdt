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

import '../../utils/blobs.dart';
import '../../utils/failing_document.dart';
import '../../utils/mock_relay_client.dart';
import '../../utils/original_fault.dart';

class _UnencodableChange extends Fake implements Change {
  @override
  final OperationId id =
      OperationId(PeerId.generate(), HybridLogicalClock(l: 1, c: 1));

  @override
  Uint8List toBytes() => throw StateError('cannot encode');
}

/// Another peer, which makes one change for each letter it writes.
class _Author {
  _Author() : document = CRDTDocument(peerId: PeerId.generate()) {
    text = CRDTFugueTextHandler(document, 'content');
  }

  final CRDTDocument document;
  late final CRDTFugueTextHandler text;

  /// Appends [letters], and returns the blobs of their changes.
  List<String> write(String letters) {
    final before = document.getVersionVector();
    for (final letter in letters.split('')) {
      text.insert(text.length, letter);
    }
    return [
      for (final change in document.exportChangesNewerThan(before))
        base64Encode(change.toBytes()),
    ];
  }

  /// A new author that has read all the changes of this one.
  _Author read() => _Author()..document.importChanges(document.exportChanges());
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
      expect(client.sentMessages, isEmpty);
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

    test('a push takes what fits under maxMessageSize, to the last byte',
        () async {
      handler
        ..insert(0, 'a')
        ..insert(1, 'b');
      // What the two changes take in a push, and the room for its fields.
      final needed = 1024 +
          document.exportChanges().fold<int>(
                0,
                (bytes, change) =>
                    bytes + base64Encode(change.toBytes()).length + 3,
              );

      for (final (maxMessageSize, pushed) in [(needed, 2), (needed - 1, 1)]) {
        final sized = RelaySyncManager(
          document: document,
          client: client,
          maxMessageSize: maxMessageSize,
        );
        addTearDown(sized.dispose);
        client.clearSentMessages();

        await sized.onWelcome(welcome());

        expect(
          client.getSentMessagesOfType<RelayPushMessage>().single.changes,
          hasLength(pushed),
          reason: 'maxMessageSize $maxMessageSize',
        );
      }
    });

    test('sends nothing once disposed', () async {
      handler.insert(0, 'a');
      await manager.onWelcome(welcome(seq: 1));
      await manager.dispose();
      client.clearSentMessages();

      await manager.onWelcome(welcome(seq: 1, compact: true));
      await manager.requestState();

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

    group('on a new connection', () {
      test('the state counts from the start of the log again', () async {
        final blobs = _Author().write('a' * 11);
        await manager.onWelcome(welcome(seq: 50));
        manager.onConnectionLost();
        expect(manager.lastKnownSeq, 50);

        manager.onChanges(
          RelayChangesMessage(
            documentId: document.documentId,
            changes: [blobs[10]],
            seq: 11,
          ),
        );
        expect(manager.lastKnownSeq, 50);

        await manager.onWelcome(
          welcome(changes: blobs.sublist(0, 10), seq: 10),
        );
        expect(handler.value, 'a' * 11);
        expect(manager.lastKnownSeq, 11);
        expect(client.sentMessages, isEmpty);
      });

      test('what the relay lacks goes in causal order', () async {
        handler.insert(0, 'a');
        await pumpEventQueue();
        await manager.onWelcome(welcome());
        await manager.onAck(
          RelayAckMessage(
            documentId: document.documentId,
            seq: 1,
            count: 1,
            logLength: 1,
            compact: false,
          ),
        );
        manager.onConnectionLost();
        client.clearSentMessages();
        handler.insert(1, 'b');
        await pumpEventQueue();

        await manager.onWelcome(welcome());

        final push = client.getSentMessagesOfType<RelayPushMessage>().single;
        expect(push.changes, [
          for (final change in document.exportChanges())
            base64Encode(change.toBytes()),
        ]);
      });

      test('no snapshot covers what only the last relay had', () async {
        await manager.onWelcome(welcome(seq: 50));
        manager.onConnectionLost();
        await manager.onWelcome(welcome());
        handler.insert(0, 'a');
        await pumpEventQueue();

        // Another client wrote the entries from 1 to 9.
        await manager.onAck(
          RelayAckMessage(
            documentId: document.documentId,
            seq: 10,
            count: 1,
            logLength: 10,
            compact: true,
          ),
        );

        expect(manager.lastKnownSeq, 0);
        expect(
          client.getSentMessagesOfType<RelaySnapshotUploadMessage>(),
          isEmpty,
        );
      });
    });

    test('a state that comes before the ack sends nothing again', () async {
      await manager.onWelcome(welcome());
      handler.insert(0, 'a');
      await pumpEventQueue();
      handler.insert(1, 'b');

      await manager.onWelcome(welcome());
      await pumpEventQueue();
      Iterable<RelayPushMessage> pushes() =>
          client.getSentMessagesOfType<RelayPushMessage>();
      expect(pushes().single.changes, hasLength(1));

      await manager.onAck(
        RelayAckMessage(
          documentId: document.documentId,
          seq: 1,
          count: 1,
          logLength: 1,
          compact: false,
        ),
      );
      expect(pushes(), hasLength(2));
      expect(pushes().last.changes, hasLength(1));
      expect(manager.pendingChangesCount, 1);
    });

    test('a state older than an ack and a change sends neither back', () async {
      await manager.onWelcome(welcome());
      handler.insert(0, 'a');
      await pumpEventQueue();
      await manager.onAck(
        RelayAckMessage(
          documentId: document.documentId,
          seq: 1,
          count: 1,
          logLength: 1,
          compact: false,
        ),
      );
      manager.onChanges(
        RelayChangesMessage(
          documentId: document.documentId,
          changes: blobsOfText('b'),
          seq: 2,
        ),
      );

      await manager.onWelcome(welcome());

      expect(manager.pendingChangesCount, 0);
      expect(client.getSentMessagesOfType<RelayPushMessage>(), hasLength(1));
    });

    test('changes the relay holds twice go in once', () async {
      final blobs = _Author().write('abcd');
      final first = blobs.sublist(0, 2);
      final last = blobs.sublist(2);

      await manager.onWelcome(welcome(changes: [...first, ...first], seq: 4));
      manager.onChanges(
        RelayChangesMessage(
          documentId: document.documentId,
          changes: [...last, ...last],
          seq: 8,
        ),
      );

      expect(client.lastFault, isNull);
      expect(handler.value, 'abcd');
      expect(manager.lastKnownSeq, 8);
    });

    test('a change that comes before the first state hides none before it',
        () async {
      final author = _Author();
      final first = author.write('a');
      // A change made after a prune does not name what came before it.
      author.document.takeSnapshot();
      final second = author.write('b');

      manager.onChanges(
        RelayChangesMessage(
          documentId: document.documentId,
          changes: second,
          seq: 2,
        ),
      );
      await manager.onWelcome(
        welcome(changes: [...first, ...second], seq: 2),
      );

      expect(handler.value, 'ab');
      expect(manager.lastKnownSeq, 2);
    });

    test('a snapshot it cannot merge goes in when it holds nothing new',
        () async {
      handler.insert(0, 'a');
      final own = [
        for (final change in document.exportChanges())
          base64Encode(change.toBytes()),
      ];
      document.takeSnapshot();
      final other = _Author()..write('b');
      document.importChanges(other.document.exportChanges());

      final imported = await manager.onWelcome(
        welcome(
          snapshot: base64Encode(other.document.takeSnapshot().toBytes()),
          changes: own,
          seq: 2,
        ),
      );

      expect(client.lastFault, isNull);
      expect(imported, isTrue);
      expect(handler.value.split(''), unorderedEquals(['a', 'b']));
    });

    group('changes that only the snapshot of the document holds', () {
      late _Author author;
      late List<String> blobs;
      late List<SyncFault> faults;

      /// Gives [document] what [author] wrote, as a snapshot alone.
      void restoreSnapshot() {
        author = _Author();
        blobs = author.write('abc');
        document.importSnapshot(author.document.takeSnapshot());
      }

      setUp(() {
        faults = [];
        final sub = client.faults.listen(faults.add);
        addTearDown(sub.cancel);
      });

      RelayChangesMessage changes(List<String> blobs, {required int seq}) =>
          RelayChangesMessage(
            documentId: document.documentId,
            changes: blobs,
            seq: seq,
          );

      RelayAckMessage ack({bool compact = false}) => RelayAckMessage(
            documentId: document.documentId,
            seq: 1,
            count: 1,
            logLength: 1,
            compact: compact,
          );

      Iterable<RelayStateRequestMessage> requests() =>
          client.getSentMessagesOfType<RelayStateRequestMessage>();

      test('stop the client with one fault, until a state has them', () async {
        restoreSnapshot();

        expect(
          await manager.onWelcome(welcome(seq: 1, compact: true)),
          isFalse,
        );
        handler.insert(3, '!');
        await pumpEventQueue();
        expect(
          await manager.onWelcome(
            welcome(changes: blobs.sublist(0, 2), seq: 2, compact: true),
          ),
          isFalse,
        );
        await pumpEventQueue();
        expect(faults.single.kind, SyncFaultKind.data);
        expect(client.sentMessages, isEmpty);
        expect(manager.pendingChangesCount, 1);

        expect(await manager.onWelcome(welcome(changes: blobs, seq: 3)), true);
        await pumpEventQueue();
        expect(faults, hasLength(1));
        expect(
          client.getSentMessagesOfType<RelayPushMessage>().single.changes,
          hasLength(1),
        );
        expect(handler.value, 'abc!');
      });

      test('are found in the first state that goes in', () async {
        restoreSnapshot();
        await manager.onWelcome(welcome(changes: ['bm90IGEgY2hhbmdl']));

        expect(await manager.onWelcome(welcome()), isFalse);

        expect(faults, hasLength(2));
        expect(client.sentMessages, isEmpty);
      });

      test('are found again on the next connection', () async {
        restoreSnapshot();
        await manager.onWelcome(welcome());
        manager.onConnectionLost();
        expect(await manager.onWelcome(welcome()), isFalse);
        await pumpEventQueue();
        expect(faults, hasLength(2));
      });

      test('ask for the state when their author is heard', () async {
        restoreSnapshot();
        final other = blobsOfText('x').single;
        await manager.onWelcome(welcome());

        manager.onChanges(changes([other], seq: 1));
        expect(requests(), isEmpty);
        expect(handler.value, contains('x'));

        manager.onChanges(changes([blobs[0]], seq: 2));
        expect(requests(), hasLength(1));
        manager
          ..onChanges(changes([blobs[1]], seq: 3))
          ..onChanges(changes([blobs[2]], seq: 4));
        expect(requests(), hasLength(1));

        await manager.onWelcome(
          welcome(changes: [other, ...blobs.sublist(0, 1)], seq: 2),
        );
        expect(requests(), hasLength(2));
        manager.onChanges(changes([blobs[2]], seq: 5));
        expect(
          await manager.onWelcome(welcome(changes: [other, ...blobs], seq: 4)),
          isTrue,
        );
        expect(requests(), hasLength(2));
      });

      test('ask again after an answer that cannot be read', () async {
        restoreSnapshot();
        await manager.onWelcome(welcome());
        manager
          ..onChanges(changes([blobs[0]], seq: 1))
          ..onChanges(changes([blobs[1]], seq: 2));

        await manager.onWelcome(welcome(changes: ['bm90IGEgY2hhbmdl']));

        expect(requests(), hasLength(2));
      });

      test('let in what a state can merge', () async {
        restoreSnapshot();
        final peer = CRDTDocument(peerId: PeerId.generate());
        CRDTFugueTextHandler(peer, 'title').insert(0, 'title');

        final imported = await manager.onWelcome(
          welcome(
            snapshot: base64Encode(peer.takeSnapshot().toBytes()),
            changes: blobsOfText('x'),
            seq: 5,
          ),
        );
        await pumpEventQueue();

        expect(imported, isFalse);
        expect(faults, hasLength(1));
        expect(CRDTFugueTextHandler(document, 'title').value, 'title');
        expect(handler.value, stringContainsInOrder(['a', 'b', 'c']));
        expect(handler.value, contains('x'));
      });

      test('keep out a snapshot that cannot merge, and what follows it',
          () async {
        restoreSnapshot();
        final peer = _Author()..write('x');
        final snapshot = base64Encode(peer.document.takeSnapshot().toBytes());
        // They do not name the change they follow: that one is pruned.
        final (logged, live) = (peer.write('y'), peer.write('z'));

        expect(
          await manager.onWelcome(
            welcome(snapshot: snapshot, changes: logged, seq: 2),
          ),
          isFalse,
        );
        manager.onChanges(changes([...logged, ...live], seq: 3));
        await pumpEventQueue();
        expect(handler.value, 'abc');
        expect(faults, hasLength(1));

        peer.document.importChanges([
          for (final blob in blobs) Change.fromBytes(base64Decode(blob)),
        ]);
        final merged = base64Encode(peer.document.takeSnapshot().toBytes());
        expect(
          await manager.onWelcome(welcome(snapshot: merged, seq: 2)),
          isTrue,
        );
        expect(handler.value, peer.text.value);
        expect(manager.lastKnownSeq, 3);
      });

      test('ask for a state that merges when any change comes, one at a time',
          () async {
        restoreSnapshot();
        final peer = _Author()..write('x');
        final snapshot = base64Encode(peer.document.takeSnapshot().toBytes());
        final live = peer.write('y' * 20);
        RelayWelcomeMessage unmergeable(int seq) => welcome(
              snapshot: snapshot,
              changes: live.sublist(0, seq - 1),
              seq: seq,
            );
        await manager.onWelcome(unmergeable(1));
        expect(requests(), isEmpty);

        for (var i = 0; i < 20; i++) {
          manager.onChanges(changes([live[i]], seq: i + 2));
        }
        expect(requests(), hasLength(1));
        // The changes that came after the request ask once more.
        await manager.onWelcome(unmergeable(2));
        expect(requests(), hasLength(2));
        for (var i = 0; i < 5; i++) {
          await manager.onWelcome(unmergeable(21));
        }
        await pumpEventQueue();
        expect(requests(), hasLength(2));
        expect(faults, hasLength(1));

        manager.onChanges(changes([blobs[0]], seq: 22));
        expect(requests(), hasLength(3));
      });

      test('are one fault, however many states cannot merge', () async {
        handler.insert(0, 'a');
        document.takeSnapshot(pruneHistory: false);
        final peer = _Author()..write('x');
        final snapshot = base64Encode(peer.document.takeSnapshot().toBytes());

        for (var seq = 1; seq < 5; seq++) {
          await manager.onWelcome(welcome(snapshot: snapshot, seq: seq));
          manager.onChanges(changes(peer.write('y'), seq: seq + 1));
        }
        await pumpEventQueue();

        expect(requests(), hasLength(4));
        expect(faults.single.error, isA<ConcurrentSnapshotException>());
      });

      test('are those a relay snapshot brought, once a newer one hides them',
          () async {
        author = _Author()..write('abc');
        await manager.onWelcome(
          welcome(
            snapshot: base64Encode(author.document.takeSnapshot().toBytes()),
            seq: 3,
          ),
        );
        manager.onChanges(changes(author.write('d'), seq: 4));
        await manager.uploadSnapshot(4);
        client.clearSentMessages();
        manager.onConnectionLost();

        expect(await manager.onWelcome(welcome()), isFalse);

        await pumpEventQueue();
        expect(client.sentMessages, isEmpty);
        expect(faults.single.kind, SyncFaultKind.data);
      });

      test('are those pruned before their ack, once the relay had them',
          () async {
        handler.insert(0, 'a');
        await pumpEventQueue();
        document.takeSnapshot();
        await manager.onWelcome(welcome());
        await manager.onAck(ack());
        handler.insert(1, 'b');
        await pumpEventQueue();
        document.takeSnapshot(pruneHistory: false);
        manager.onConnectionLost();

        expect(await manager.onWelcome(welcome()), isFalse);
      });

      test('are not those the history holds too', () async {
        author = _Author()..write('abc');
        document
          ..importChanges(author.document.exportChanges())
          ..takeSnapshot(pruneHistory: false);

        expect(await manager.onWelcome(welcome()), isTrue);

        expect(
          client.getSentMessagesOfType<RelayPushMessage>().single.changes,
          hasLength(3),
        );
      });

      test('are not those still in the queue', () async {
        handler.insert(0, 'a');
        await pumpEventQueue();
        document.takeSnapshot();
        expect(document.exportChanges(), isEmpty);

        expect(await manager.onWelcome(welcome()), isTrue);

        expect(
          client.getSentMessagesOfType<RelayPushMessage>().single.changes,
          hasLength(1),
        );
      });

      test('are not those of a snapshot of the relay', () async {
        author = _Author()..write('abc');
        final state = welcome(
          snapshot: base64Encode(author.document.takeSnapshot().toBytes()),
          seq: 3,
        );
        await manager.onWelcome(state);
        manager.onConnectionLost();

        expect(await manager.onWelcome(state), isTrue);
        expect(client.sentMessages, isEmpty);
      });

      test('are not those a later state is too old for', () async {
        await manager.onWelcome(welcome());
        handler.insert(0, 'a');
        await pumpEventQueue();
        await manager.onAck(ack());
        document.takeSnapshot();

        expect(await manager.onWelcome(welcome()), isTrue);
        expect(client.lastFault, isNull);
      });

      test('never come from a compaction, which waits for the acks', () async {
        handler.insert(0, 'a');
        await pumpEventQueue();

        await manager.onWelcome(welcome(seq: 1, compact: true));
        handler.insert(1, 'b');
        await manager.onAck(ack());
        await pumpEventQueue();
        Iterable<RelaySnapshotUploadMessage> uploads() =>
            client.getSentMessagesOfType<RelaySnapshotUploadMessage>();
        expect(uploads(), isEmpty);
        expect(document.snapshot, isNull);

        await manager.onAck(ack());
        expect(uploads().single.upToSeq, 1);
        await manager.onAck(ack());
        expect(uploads(), hasLength(1));
      });
    });

    group('a change with a missing dependency', () {
      late _Author author;

      setUp(() => author = _Author());

      RelayChangesMessage changes(List<String> blobs, {required int seq}) =>
          RelayChangesMessage(
            documentId: document.documentId,
            changes: blobs,
            seq: seq,
          );

      Iterable<RelayStateRequestMessage> requests() =>
          client.getSentMessagesOfType<RelayStateRequestMessage>();

      test('asks for the state, which completes the text', () async {
        final blobs = author.write('ab');
        await manager.onWelcome(welcome());

        manager.onChanges(changes([blobs[1]], seq: 2));
        expect(requests(), hasLength(1));
        expect(manager.lastKnownSeq, 0);

        await manager.onWelcome(
          welcome(changes: blobs, seq: 2, compact: true),
        );
        expect(handler.value, 'ab');
        expect(manager.lastKnownSeq, 2);
        expect(client.lastFault, isNull);
        expect(requests(), hasLength(1));
        expect(
          client
              .getSentMessagesOfType<RelaySnapshotUploadMessage>()
              .single
              .upToSeq,
          2,
        );
      });

      test('asks once and is one fault, whatever comes behind it', () async {
        final first = author.write('a');
        final other = author.read().write('b').single;
        final blobs = [...first, ...author.write('a' * 21)];
        await manager.onWelcome(welcome());
        final faults = <SyncFault>[];
        final sub = client.faults.listen(faults.add);
        addTearDown(sub.cancel);

        for (var i = 1; i <= 20; i++) {
          manager.onChanges(changes([blobs[i]], seq: i));
        }
        expect(requests(), hasLength(1));

        for (var i = 0; i < 2; i++) {
          await manager.onWelcome(
            welcome(changes: blobs.sublist(1, 21), seq: 20),
          );
        }
        manager
          ..onChanges(changes([blobs[21]], seq: 21))
          ..onChanges(changes([other], seq: 22));
        await pumpEventQueue();

        expect(requests(), hasLength(1));
        expect(faults.single.kind, SyncFaultKind.data);
        expect(manager.lastKnownSeq, 0);
      });

      test('goes in when the dependency arrives', () async {
        final blobs = author.write('abc');
        final other = blobsOfText('x').single;
        await manager.onWelcome(welcome());

        manager
          ..onChanges(changes([other, blobs[1]], seq: 2))
          ..onChanges(changes([blobs[2], blobs[1]], seq: 4));
        expect(manager.lastKnownSeq, 1);

        manager.onChanges(changes([blobs[0]], seq: 5));
        expect(handler.value, contains('abc'));
        expect(manager.lastKnownSeq, 5);
      });

      test('that comes before the first state is asked for after it', () async {
        final blobs = author.write('ab');
        manager.onChanges(changes([blobs[1]], seq: 2));
        expect(client.sentMessages, isEmpty);

        await manager.onWelcome(welcome());

        expect(requests(), hasLength(1));
        expect(client.lastFault, isNull);
      });

      test('in the first state is one fault, and nothing after it is covered',
          () async {
        final blobs = author.write('abc');
        final other = blobsOfText('x').single;

        final imported = await manager.onWelcome(
          welcome(
            changes: [blobs[0], blobs[2], other],
            seq: 3,
            compact: true,
          ),
        );

        expect(imported, isTrue);
        expect(manager.lastKnownSeq, 1);
        expect(client.lastFault!.kind, SyncFaultKind.data);
        expect(client.sentMessages, isEmpty);

        manager.onChanges(changes([blobs[1]], seq: 4));
        expect(handler.value, stringContainsInOrder(['a', 'b', 'c']));
        expect(manager.lastKnownSeq, 4);
      });

      test('in the first state names only what the relay lacks', () async {
        final blobs = author.write('abc');
        final ids = [
          for (final change in author.document.exportChanges()) '${change.id}',
        ];

        await manager.onWelcome(
          welcome(changes: [blobs[2], blobs[1]], seq: 2),
        );

        expect(requests(), isEmpty);
        expect(
          '${client.lastFault!.error}',
          allOf(contains(ids[0]), isNot(contains(ids[1]))),
        );
      });

      test('that comes during a request is asked for after the answer',
          () async {
        final blobs = author.write('ab');
        final later = _Author().write('cd');
        await manager.onWelcome(welcome());

        manager
          ..onChanges(changes([blobs[1]], seq: 2))
          ..onChanges(changes([later[1]], seq: 4));
        expect(requests(), hasLength(1));

        await manager.onWelcome(welcome(changes: blobs, seq: 2));
        expect(requests(), hasLength(2));
        expect(client.lastFault, isNull);

        await manager.onWelcome(
          welcome(changes: [...blobs, ...later], seq: 4),
        );
        expect(requests(), hasLength(2));
        expect(manager.lastKnownSeq, 4);
      });

      test('is not judged on a state asked for before it', () async {
        final blobs = author.write('ab');
        await manager.onWelcome(welcome());
        await manager.requestState();
        manager.onChanges(changes([blobs[1]], seq: 2));

        await manager.onWelcome(welcome());
        expect(client.lastFault, isNull);

        await manager.onWelcome(welcome());
        expect(client.lastFault, isNotNull);
        expect(requests(), hasLength(2));
      });

      test('that the version of the document hides is one fault too', () async {
        author.write('a');
        final reader = author.read();
        author.document.takeSnapshot();
        final unlinked = author.write('b').single;
        final linked = reader.write('x').single;
        await manager.onWelcome(welcome(changes: [unlinked], seq: 1));

        manager.onChanges(changes([linked], seq: 2));
        await manager.onWelcome(
          welcome(changes: [unlinked, linked], seq: 2),
        );

        expect(requests(), hasLength(1));
        expect(client.lastFault, isNotNull);
      });

      test('is asked for again on a new connection', () async {
        final blobs = author.write('ab');
        await manager.onWelcome(welcome());
        manager
          ..onChanges(changes([blobs[1]], seq: 2))
          ..onConnectionLost();

        await manager.onWelcome(welcome());
        manager.onChanges(changes([blobs[1]], seq: 2));

        expect(requests(), hasLength(2));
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

    test('a room state the document throws on is one data fault', () async {
      final cause = OriginalFault();
      final document = FailingDocument(cause);
      final client = MockRelayClient(
        document: document,
        author: document.peerId,
      );
      final manager = RelaySyncManager(document: document, client: client);
      addTearDown(manager.dispose);
      final faults = <SyncFault>[];
      client.faults.listen(faults.add);

      final imported = await manager.onWelcome(
        RelayWelcomeMessage(
          documentId: document.documentId,
          sessionId: 's',
          changes: _Author().write('a'),
          seq: 1,
          logLength: 1,
          compact: false,
        ),
      );
      await pumpEventQueue();

      expect(imported, isFalse);
      expect(faults.single.error, same(cause.error));
      expect(client.sentMessages, isEmpty);
    });

    test('a snapshot it cannot merge is a data fault', () async {
      final document = CRDTDocument(peerId: PeerId.generate());
      final client = MockRelayClient(
        document: document,
        author: document.peerId,
      );
      final manager = RelaySyncManager(document: document, client: client);
      addTearDown(manager.dispose);
      CRDTFugueTextHandler(document, 'content').insert(0, 'a');
      document.takeSnapshot(pruneHistory: false);

      final other = _Author()..write('b');
      final imported = await manager.onWelcome(
        RelayWelcomeMessage(
          documentId: document.documentId,
          sessionId: 's',
          snapshot: base64Encode(other.document.takeSnapshot().toBytes()),
          changes: const [],
          seq: 1,
          logLength: 0,
          compact: false,
        ),
      );

      expect(imported, isFalse);
      expect(client.lastFault!.error, isA<ConcurrentSnapshotException>());
      expect(client.sentMessages, isEmpty);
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
