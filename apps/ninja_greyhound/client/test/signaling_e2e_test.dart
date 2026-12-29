// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

// End-to-end test against the signaling Worker on ws://localhost:8788: start
// `npx wrangler dev` in ../server, then run:
//   flutter test --dart-define=E2E=true test/signaling_e2e_test.dart
import 'dart:math';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:ninja_greyhound_client/config.dart';

const _e2e = bool.fromEnvironment('E2E');

const _limit = Duration(seconds: 10);

/// Returns once [done] is true, checked now and at each of [events].
Future<void> _until(Stream<Object?> events, bool Function() done) async {
  if (done()) {
    return;
  }
  await events.firstWhere((_) => done()).timeout(_limit);
}

TransportSignalingClient _makeClient(String roomId, String token) {
  final client = TransportSignalingClient(
    connector: WebSocketSignalingConnector(roomUrl(kSignalingUrl, roomId)),
    token: token,
  );
  addTearDown(client.close);
  return client;
}

void main() {
  test(
    'only peers with the token of the room meet',
    skip: _e2e ? false : 'requires `wrangler dev` (run with -DE2E=true)',
    () async {
      final room = 'e2e${Random().nextInt(1 << 30)}';
      final a = _makeClient(room, 'secret');
      final b = _makeClient(room, 'secret');
      final intruder = _makeClient(room, 'guess');
      final aId = PeerId.generate();
      final bId = PeerId.generate();

      expect(await a.join(room: room, peerId: aId).timeout(_limit), isTrue);
      final bSeenByA = a.peerEvents.first.timeout(_limit);
      expect(await b.join(room: room, peerId: bId).timeout(_limit), isTrue);
      await bSeenByA;
      expect(a.peers, {bId});
      expect(b.peers, {aId});

      final seen = <SignalingPeerEvent>[];
      a.peerEvents.listen(seen.add);
      b.peerEvents.listen(seen.add);
      final refused = intruder.errors.first.timeout(_limit);
      // The join ends by refusal or by timeout: only the refusal matters.
      intruder.join(room: room, peerId: PeerId.generate()).ignore();

      await refused;
      expect(intruder.refusal?.code, 'JOIN_REFUSED');
      expect(intruder.peers, isEmpty);
      // The frames of a socket are in order: what the Worker told the others
      // about the intruder arrives before these signals.
      final atB = b.payloads.first.timeout(_limit);
      await a.send(bId, 'fence').timeout(_limit);
      await atB;
      final atA = a.payloads.first.timeout(_limit);
      await b.send(aId, 'fence').timeout(_limit);
      await atA;
      expect(seen, isEmpty);
      expect(a.peers, {bId});
      expect(b.peers, {aId});
    },
  );

  test(
    'the client of the app joins with its key, and reads each refusal',
    skip: _e2e ? false : 'requires `wrangler dev` (run with -DE2E=true)',
    () async {
      final access = ninjaConfig.access!;
      final room = 'e2e${Random().nextInt(1 << 30)}';
      final peerId = PeerId.generate();
      CRDTSyncClient open(RoomKey key, {PeerId? peerId}) {
        final document = CRDTDocument(documentId: room, peerId: peerId);
        final client = access.createClient(document, [], key);
        addTearDown(document.dispose);
        addTearDown(client.dispose);
        client.connect().ignore();
        return client;
      }

      Future<void> refusedFor(
        CRDTSyncClient client,
        RoomRefusalReason reason,
      ) => _until(
        client.faults,
        () => access.refusalOf(client)?.reason == reason,
      );

      Future<void> reaches(CRDTSyncClient client, ConnectionStatus status) =>
          _until(
            client.connectionStatus,
            () => client.connectionStatusValue == status,
          );

      final right = await access.createKey(room, 'secret-word');
      final wrong = await access.createKey(room, 'another-word');

      final first = open(right, peerId: peerId);
      await reaches(first, ConnectionStatus.connected);
      expect(access.refusalOf(first), isNull);

      final stranger = open(wrong);
      await refusedFor(stranger, RoomRefusalReason.password);
      await reaches(stranger, ConnectionStatus.error);

      final otherTab = open(right, peerId: peerId);
      await refusedFor(first, RoomRefusalReason.replaced);
      await reaches(first, ConnectionStatus.error);
      await reaches(otherTab, ConnectionStatus.connected);

      // It would call the next peers over WebRTC, which a test does not have.
      otherTab.dispose();
      for (var i = 0; i < 8; i++) {
        final peer = _makeClient(room, right.token);
        final joined = peer.join(room: room, peerId: PeerId.generate());
        expect(await joined.timeout(_limit), isTrue);
      }
      final late = open(right);
      await refusedFor(late, RoomRefusalReason.full);
      // Unlike the other refusals, a full room is tried again.
      await reaches(late, ConnectionStatus.reconnecting);
    },
  );
}
