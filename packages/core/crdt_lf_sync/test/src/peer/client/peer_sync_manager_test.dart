// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_sync_manager.dart';
import 'package:hlc_dart/hlc_dart.dart';
import 'package:mocktail/mocktail.dart' show Fake;
import 'package:test/test.dart';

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
  });
}
