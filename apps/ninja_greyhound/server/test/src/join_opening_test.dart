// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:ninja_greyhound_server/ninja_greyhound_server.dart';
import 'package:test/test.dart';

void main() {
  final peerId = PeerId.parse('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');

  test('rebuilds a join without its token', () {
    final join = SignalingJoinMessage(
      documentId: 'room',
      peerId: peerId,
      token: 'hippopotamus',
      protocolVersion: 7,
    );

    final opening = rebuildJoinOpening(join.toJson())!;

    expect(opening.peerId, peerId);
    expect(opening.message.toJson(), join.toJson()..remove('token'));
  });

  test('throws on an unreadable join', () {
    expect(
      () => rebuildJoinOpening({'type': 60, 'documentId': 'room'}),
      throwsA(isA<TypeError>()),
    );
  });
}
