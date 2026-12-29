// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_strings.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_sync_manager.dart';
import 'package:crdt_lf_sync/src/peer/common/common.dart';
import 'package:hlc_dart/hlc_dart.dart';
import 'package:mocktail/mocktail.dart' show Fake;
import 'package:test/test.dart';

import '../../utils/failing_document.dart';
import '../../utils/original_fault.dart';

class _UnencodableChange extends Fake implements Change {
  @override
  final OperationId id =
      OperationId(PeerId.generate(), HybridLogicalClock(l: 1, c: 1));

  @override
  Uint8List toBytes() => throw StateError('cannot encode');
}

/// A document whose only change is a [_UnencodableChange].
class _UnencodableDocument extends Fake implements CRDTDocument {
  final StreamController<Change> changes = StreamController.broadcast();
  final Change change = _UnencodableChange();

  @override
  String get documentId => 'doc';

  @override
  Stream<Change> get localChanges => changes.stream;

  @override
  Snapshot? get snapshot => null;

  @override
  List<Change> exportChangesNewerThan(VersionVector remote) =>
      remote.isEmpty ? [change] : [];
}

/// A change of a peer on the document `doc`.
Change _remoteChange() {
  final document = CRDTDocument(documentId: 'doc');
  CRDTFugueTextHandler(document, 'text').insert(0, 'x');
  final change = document.exportChanges().single;
  document.dispose();
  return change;
}

Future<void> _refuse({
  required String code,
  required String reason,
  SyncFault? cause,
}) async {}

void main() {
  group('PeerSyncManager', () {
    late _UnencodableDocument document;
    late PeerSyncManager manager;
    late List<Object> faults;
    late List<Message> sent;
    late List<Object> zoneErrors;

    setUp(() {
      document = _UnencodableDocument();
      faults = [];
      sent = [];
      zoneErrors = [];
      manager = PeerSyncManager(
        document: document,
        send: (message) async => sent.add(message),
        reportFault: (reason, error, [stackTrace]) => faults.add(error),
        refuse: _refuse,
      );
    });

    tearDown(() => manager.dispose());

    /// Runs [body], and collects what ends in the zone.
    Future<void> guarded(void Function() body) async {
      runZonedGuarded(body, (error, _) => zoneErrors.add(error));
      await pumpEventQueue();
    }

    void open(VersionVector versionVector) => manager.onOpen(
          remotePeer: PeerId.generate(),
          versionVector: versionVector,
          maxMessageSize: 64 * 1024,
        );

    test('a state it cannot prepare is one fault, also at the next pings',
        () async {
      await guarded(() {
        manager.start();
        open(VersionVector({}));
        manager
          ..onPing(VersionVector({}))
          ..onPing(VersionVector({}));
      });

      expect(zoneErrors, isEmpty);
      expect(faults.single, isA<StateError>());
      expect(sent, isEmpty);
    });

    test('a state it cannot prepare again, after one it could, is a new fault',
        () async {
      final upToDate =
          VersionVector({PeerId.generate(): HybridLogicalClock.initialize()});
      await guarded(() {
        open(VersionVector({}));
        manager
          ..onPing(upToDate)
          ..onPing(VersionVector({}));
      });

      expect(faults, hasLength(2));
    });

    test('a local change it cannot encode is one fault', () async {
      await guarded(() {
        manager.start();
        final seen = {PeerId.generate(): HybridLogicalClock.initialize()};
        open(VersionVector(seen));
        document.changes.add(document.change);
      });
      await guarded(() => manager.onPing(VersionVector({})));

      expect(zoneErrors, isEmpty);
      expect(faults.single, isA<StateError>());
      expect(sent, isEmpty);
    });

    group('over a real document', () {
      PeerSyncManager managerOf(
        CRDTDocument document, {
        Future<void> Function()? sending,
      }) {
        final manager = PeerSyncManager(
          document: document,
          send: (message) async {
            sent.add(message);
            await sending?.call();
          },
          reportFault: (reason, error, [stackTrace]) {
            faults.add((reason, error, '$stackTrace'));
          },
          refuse: _refuse,
        );
        addTearDown(manager.dispose);
        addTearDown(document.dispose);
        return manager;
      }

      test('a state or a change the document throws on is a fault', () async {
        final cause = OriginalFault();
        final manager = managerOf(FailingDocument(cause));
        final change = _remoteChange();

        await manager.importState(
          PeerStateMessage(documentId: 'doc', changes: [change]),
        );
        manager.applyChange(change);

        expect(faults, [
          (PeerStrings.importState, cause.error, '${cause.stackTrace}'),
          (
            PeerStrings.applyChange(change.id),
            cause.error,
            '${cause.stackTrace}',
          ),
        ]);
      });

      /// A document with one change for each of [texts].
      (CRDTDocument, CRDTFugueTextHandler) documentWith(List<String> texts) {
        final document = CRDTDocument(documentId: 'doc');
        final text = CRDTFugueTextHandler(document, 'text');
        for (final value in texts) {
          text.insert(0, value);
        }
        return (document, text);
      }

      void openWith(PeerSyncManager manager, {int? maxMessageSize}) =>
          manager.onOpen(
            remotePeer: PeerId.generate(),
            versionVector: VersionVector({}),
            maxMessageSize: maxMessageSize,
          );

      List<OperationId> idsOf(Iterable<Change> changes) =>
          [for (final change in changes) change.id];

      List<OperationId> sentIn(Message message) =>
          idsOf((message as PeerStateMessage).changes);

      test('a local change made before the link opens goes in the state alone',
          () async {
        final (document, text) = documentWith([]);
        final manager = managerOf(document)..start();
        text.insert(0, 'a');
        await pumpEventQueue();
        expect(sent, isEmpty);

        openWith(manager);
        await pumpEventQueue();
        expect(sentIn(sent.single), idsOf(document.exportChanges()));
      });

      test('a ping while a state is on its way gets no second one', () async {
        final (document, _) = documentWith(['a']);
        final gate = Completer<void>();
        final manager = managerOf(document, sending: () => gate.future);

        openWith(manager);
        manager.onPing(VersionVector({}));
        expect(sent, hasLength(1));

        gate.complete();
        await pumpEventQueue();
        manager.onPing(VersionVector({}));
        expect(sent, hasLength(2));
      });

      test('a snapshot goes once, the changes and a new snapshot still go',
          () async {
        final (document, text) = documentWith(['a']);
        final first = document.takeSnapshot();
        final manager = managerOf(document);
        Future<List<PeerStateMessage>> atPing() async {
          sent.clear();
          manager.onPing(VersionVector({}));
          await pumpEventQueue();
          return sent.cast<PeerStateMessage>().toList();
        }

        openWith(manager);
        await pumpEventQueue();
        expect((sent.single as PeerStateMessage).snapshot!.id, first.id);
        expect(await atPing(), isEmpty);

        text.insert(1, 'b');
        final withChange = (await atPing()).single;
        expect(withChange.snapshot, isNull);
        expect(withChange.changes, hasLength(1));

        final second = document.takeSnapshot();
        expect((await atPing()).single.snapshot!.id, second.id);
      });

      group('under maxMessageSize', () {
        // What a message keeps for its fields: a fixed reserve and the id of
        // the document.
        const reserve = 1024 + 'doc'.length;

        int base64Size(List<int> bytes) => base64Encode(bytes).length;

        /// The bytes [change] takes in a state, with its quotes and comma.
        int sizeInState(Change change) => base64Size(change.toBytes()) + 3;

        test('a state fills each message to the last byte, in order', () async {
          // From five peers: no change depends on another, so none is larger.
          final document = CRDTDocument(documentId: 'doc')
            ..importChanges([for (var i = 0; i < 5; i++) _remoteChange()]);
          final changes = document.exportChanges();
          final size = sizeInState(changes.first);
          expect(changes.map(sizeInState), everyElement(size));

          openWith(
            managerOf(document),
            maxMessageSize: reserve + size * 2,
          );
          await pumpEventQueue();

          final ids = idsOf(changes);
          expect(
            sent.map(sentIn),
            [ids.sublist(0, 2), ids.sublist(2, 4), ids.sublist(4)],
          );
          expect(faults, isEmpty);
        });

        test('a snapshot goes in the first message alone', () async {
          final (document, text) = documentWith(['a' * 500]);
          final snapshot = document.takeSnapshot();
          text
            ..insert(0, 'b')
            ..insert(0, 'c');

          openWith(
            managerOf(document),
            maxMessageSize: reserve + base64Size(snapshot.toBytes()),
          );
          await pumpEventQueue();

          final states = sent.cast<PeerStateMessage>();
          expect(states.first.snapshot!.id, snapshot.id);
          expect(states.first.changes, isEmpty);
          expect(states.skip(1).map((state) => state.snapshot), [null]);
          expect(states.last.changes, hasLength(2));
          expect(faults, isEmpty);
        });

        test('a change that fits to the last byte goes', () async {
          final (document, text) = documentWith(['a']);
          final size = sizeInState(document.exportChanges().single);
          openWith(managerOf(document), maxMessageSize: reserve + size);
          await pumpEventQueue();
          expect(sentIn(sent.single), hasLength(1));

          sent.clear();
          final (other, otherText) = documentWith([]);
          final manager = managerOf(other)..start();
          openWith(manager, maxMessageSize: reserve + size - 3);
          otherText.insert(0, 'a');
          await pumpEventQueue();
          final live = sent.single as PeerChangeMessage;
          expect(sizeInState(live.change), size);
          expect(text.value, otherText.value);
          expect(faults, isEmpty);
        });

        test('a state stops at the first change too large', () async {
          final (document, _) = documentWith(['a', 'b' * 2000, 'c']);
          final ids = idsOf(document.exportChanges());

          openWith(managerOf(document), maxMessageSize: reserve + 500);
          await pumpEventQueue();

          expect(sentIn(sent.single), [ids.first]);
          final (reason, error, _) = faults.single as (String, Object, String);
          expect(reason, contains('maxMessageSize'));
          expect('$error', contains('${ids[1]}'));
        });
      });

      test('a peer that states no maxMessageSize gets everything in one state',
          () async {
        final document = CRDTDocument(documentId: 'doc');
        final text = CRDTFugueTextHandler(document, 'text')..insert(0, 'a');
        final snapshot = document.takeSnapshot();
        for (var i = 0; i < 3; i++) {
          text.insert(0, 'x' * 1000);
        }

        managerOf(document)
          ..start()
          ..onOpen(
            remotePeer: PeerId.generate(),
            versionVector: VersionVector({}),
            maxMessageSize: null,
          );
        text.insert(0, 'y');
        await pumpEventQueue();

        expect(sent, hasLength(2));
        final state = sent.first as PeerStateMessage;
        expect(state.snapshot!.id, snapshot.id);
        expect(state.changes, hasLength(3));
        expect(sent.last, isA<PeerChangeMessage>());
        expect(faults, isEmpty);
      });
    });
  });
}
