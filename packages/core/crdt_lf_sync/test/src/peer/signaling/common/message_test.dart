// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/peer/signaling/common/common.dart';
import 'package:test/test.dart';

void main() {
  group('SignalingMessage', () {
    const room = 'room-1';
    final a = PeerId.generate();
    final b = PeerId.generate();

    T roundTrip<T extends Message>(T message) {
      final json =
          jsonDecode(jsonEncode(message.toJson())) as Map<String, dynamic>;
      final decoded = SignalingMessage.fromJson(json);
      expect(decoded, isA<T>());
      expect(decoded!.toJson(), message.toJson());
      expect(decoded.toString(), message.toString());
      return decoded as T;
    }

    test('every message round-trips as plain JSON', () {
      final join = roundTrip(
        SignalingJoinMessage(documentId: room, peerId: a, token: 'secret'),
      );
      expect(join.peerId, a);
      expect(join.token, 'secret');
      expect(join.protocolVersion, Protocol.protocolVersion);

      final joined = roundTrip(
        SignalingJoinedMessage(documentId: room, peers: [a, b]),
      );
      expect(joined.peers, [a, b]);

      expect(
        roundTrip(SignalingPeerJoinedMessage(documentId: room, peerId: a))
            .peerId,
        a,
      );
      expect(
        roundTrip(SignalingPeerLeftMessage(documentId: room, peerId: b)).peerId,
        b,
      );

      final signal = roundTrip(
        SignalingSignalMessage(
          documentId: room,
          to: b,
          from: a,
          payload: '{"sdp":"x"}',
        ),
      );
      expect(signal.to, b);
      expect(signal.from, a);
      expect(signal.payload, '{"sdp":"x"}');
    });

    test('codes are 60 to 64, inside the signaling range', () {
      expect(
        SignalingMessageType.values.map((type) => type.value),
        [60, 61, 62, 63, 64],
      );
    });

    test('an absent token or sender is left out of the JSON', () {
      final join = SignalingJoinMessage(documentId: room, peerId: a);
      expect(join.toJson(), {
        'type': 60,
        'documentId': room,
        'peerId': a.toString(),
        'protocolVersion': Protocol.protocolVersion,
      });
      expect(roundTrip(join).token, isNull);

      final signal =
          SignalingSignalMessage(documentId: room, to: b, payload: 'p');
      expect(signal.toJson().containsKey('from'), isFalse);
      expect(roundTrip(signal).from, isNull);
    });

    test('a join without a version reads as the first protocol version', () {
      final join = SignalingJoinMessage.fromJson({
        'type': 60,
        'documentId': room,
        'peerId': a.toString(),
      });
      expect(join.protocolVersion, Protocol.firstProtocolVersion);
    });

    test('returns null outside the signaling range', () {
      for (final type in [MessageType.ping.value, 59, 65]) {
        expect(
          SignalingMessage.fromJson({'type': type, 'documentId': room}),
          isNull,
        );
      }
    });
  });
}
