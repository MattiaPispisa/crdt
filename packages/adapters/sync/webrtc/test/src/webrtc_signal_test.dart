// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_webrtc_sync/src/webrtc_signal.dart';
import 'package:test/test.dart';
import 'package:webrtc_interface/webrtc_interface.dart';

const _lineIndexAsText = '{"session": "s", "type": "candidate", '
    '"candidate": "c", "sdpMLineIndex": "0"}';

void main() {
  test('the four signals keep their JSON shape and read back', () {
    final signals = [
      const WebRtcSignal.offer('s1', 'v=0 offer'),
      const WebRtcSignal.answer('s1', 'v=0 answer'),
      WebRtcSignal.candidate('s1', RTCIceCandidate('candidate:1', '0', 0)),
      const WebRtcSignal.bye('s1'),
    ];

    expect(signals.map((s) => jsonDecode(s.encode())), [
      {'session': 's1', 'type': 'offer', 'sdp': 'v=0 offer'},
      {'session': 's1', 'type': 'answer', 'sdp': 'v=0 answer'},
      {
        'session': 's1',
        'type': 'candidate',
        'candidate': 'candidate:1',
        'sdpMid': '0',
        'sdpMLineIndex': 0,
      },
      {'session': 's1', 'type': 'bye'},
    ]);

    for (final signal in signals) {
      final read = WebRtcSignal.decode(signal.encode())!;
      expect(read.session, signal.session);
      expect(read.type, signal.type);
      expect(read.sdp, signal.sdp);
      expect(read.candidate?.candidate, signal.candidate?.candidate);
      expect(read.candidate?.sdpMid, signal.candidate?.sdpMid);
      expect(read.candidate?.sdpMLineIndex, signal.candidate?.sdpMLineIndex);
    }
  });

  test('a candidate with no sdpMid or line index reads back', () {
    final read = WebRtcSignal.decode(
      WebRtcSignal.candidate('s', RTCIceCandidate('candidate:1', null, null))
          .encode(),
    )!;
    expect(read.candidate!.sdpMid, isNull);
    expect(read.candidate!.sdpMLineIndex, isNull);
  });

  test('only a well-formed signal of another type is of an unknown type', () {
    for (final (payload, unknown) in [
      ('{"session": "s", "type": "other"}', true),
      ('{"session": "s", "type": "bye"}', false),
      ('{"session": "s", "type": "offer"}', false),
      ('{"session": "s", "type": 1}', false),
      ('{"session": "", "type": "other"}', false),
      ('{"type": "other"}', false),
      ('[]', false),
      ('not json', false),
    ]) {
      expect(WebRtcSignal.isUnknownType(payload), unknown, reason: payload);
    }
  });

  test('anything else reads as null', () {
    for (final payload in [
      'not json',
      '[]',
      '{"type": "bye"}',
      '{"session": "", "type": "bye"}',
      '{"session": "s", "type": 1}',
      '{"session": "s", "type": "offer"}',
      '{"session": "s", "type": "answer", "sdp": 1}',
      '{"session": "s", "type": "candidate"}',
      '{"session": "s", "type": "candidate", "candidate": "c", "sdpMid": 0}',
      _lineIndexAsText,
      '{"session": "s", "type": "other"}',
    ]) {
      expect(WebRtcSignal.decode(payload), isNull, reason: payload);
    }
  });
}
