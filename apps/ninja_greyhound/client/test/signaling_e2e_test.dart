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

Future<void> _eventually(bool Function() condition, {String? reason}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting: ${reason ?? 'condition'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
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

      expect(await a.join(room: room, peerId: aId), isTrue);
      expect(await b.join(room: room, peerId: bId), isTrue);
      await _eventually(
        () => a.peers.contains(bId) && b.peers.contains(aId),
        reason: 'the two peers see each other',
      );

      final seen = <SignalingPeerEvent>[];
      a.peerEvents.listen(seen.add);
      b.peerEvents.listen(seen.add);
      // The join ends by refusal or by timeout: only the refusal matters.
      intruder.join(room: room, peerId: PeerId.generate()).ignore();

      await _eventually(
        () => intruder.refusal?.code == 'JOIN_REFUSED',
        reason: 'the other token is refused',
      );
      expect(intruder.peers, isEmpty);
      // Gives the Worker time to tell the others, if it ever did.
      await Future<void>.delayed(const Duration(seconds: 1));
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
      ) => _eventually(
        () => access.refusalOf(client)?.reason == reason,
        reason: '$reason',
      );

      final right = await access.createKey(room, 'secret-word');
      final wrong = await access.createKey(room, 'another-word');

      final first = open(right, peerId: peerId);
      await _eventually(() => first.connectionStatusValue.isConnected);
      expect(access.refusalOf(first), isNull);

      final stranger = open(wrong);
      await refusedFor(stranger, RoomRefusalReason.password);
      expect(stranger.connectionStatusValue, ConnectionStatus.error);

      final otherTab = open(right, peerId: peerId);
      await refusedFor(first, RoomRefusalReason.replaced);
      expect(first.connectionStatusValue, ConnectionStatus.error);
      await _eventually(() => otherTab.connectionStatusValue.isConnected);

      // It would call the next peers over WebRTC, which a test does not have.
      otherTab.dispose();
      for (var i = 0; i < 8; i++) {
        final peer = _makeClient(room, right.token);
        expect(await peer.join(room: room, peerId: PeerId.generate()), isTrue);
      }
      final late = open(right);
      await refusedFor(late, RoomRefusalReason.full);
      expect(late.connectionStatusValue, isNot(ConnectionStatus.error));
    },
  );
}
