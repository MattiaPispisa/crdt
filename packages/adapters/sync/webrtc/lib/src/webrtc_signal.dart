// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:webrtc_interface/webrtc_interface.dart' show RTCIceCandidate;

/// The kind of a [WebRtcSignal].
enum WebRtcSignalType {
  /// The dialer's session description.
  offer,

  /// The answer to an [offer].
  answer,

  /// An ICE candidate.
  candidate,

  /// The sender dropped the session.
  bye,
}

/// One signaling payload of a WebRTC session, as JSON:
///
/// ```json
/// {"session": "9f2c…", "type": "offer", "sdp": "v=0…"}
/// {"session": "9f2c…", "type": "answer", "sdp": "v=0…"}
/// {"session": "9f2c…", "type": "candidate", "candidate": "candidate:…",
///  "sdpMid": "0", "sdpMLineIndex": 0}
/// {"session": "9f2c…", "type": "bye"}
/// ```
class WebRtcSignal {
  /// An offer of [session].
  const WebRtcSignal.offer(this.session, String this.sdp)
      : type = WebRtcSignalType.offer,
        candidate = null;

  /// An answer of [session].
  const WebRtcSignal.answer(this.session, String this.sdp)
      : type = WebRtcSignalType.answer,
        candidate = null;

  /// A [candidate] of [session].
  const WebRtcSignal.candidate(this.session, RTCIceCandidate this.candidate)
      : type = WebRtcSignalType.candidate,
        sdp = null;

  /// The end of [session].
  const WebRtcSignal.bye(this.session)
      : type = WebRtcSignalType.bye,
        sdp = null,
        candidate = null;

  /// The session the signal belongs to, chosen by the dialer.
  final String session;

  /// The kind of signal.
  final WebRtcSignalType type;

  /// The SDP of an offer or an answer.
  final String? sdp;

  /// The ICE candidate of a candidate signal.
  final RTCIceCandidate? candidate;

  /// Reads [payload]; `null` when it is not a signal.
  static WebRtcSignal? decode(String payload) {
    try {
      final json = jsonDecode(payload);
      if (json is! Map<String, dynamic>) {
        return null;
      }
      final session = json['session'];
      final type = json['type'];
      if (session is! String || session.isEmpty || type is! String) {
        return null;
      }
      final sdp = json['sdp'];
      switch (type) {
        case 'offer' when sdp is String:
          return WebRtcSignal.offer(session, sdp);
        case 'answer' when sdp is String:
          return WebRtcSignal.answer(session, sdp);
        case 'candidate':
          final candidate = json['candidate'];
          final sdpMid = json['sdpMid'];
          final sdpMLineIndex = json['sdpMLineIndex'];
          if (candidate is! String ||
              sdpMid is! String? ||
              sdpMLineIndex is! int?) {
            return null;
          }
          return WebRtcSignal.candidate(
            session,
            RTCIceCandidate(candidate, sdpMid, sdpMLineIndex),
          );
        case 'bye':
          return WebRtcSignal.bye(session);
      }
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Whether [payload] is a signal of a type this version does not know.
  static bool isUnknownType(String payload) {
    try {
      return switch (jsonDecode(payload)) {
        {'session': final String session, 'type': final String type} =>
          session.isNotEmpty &&
              !WebRtcSignalType.values.any((known) => known.name == type),
        _ => false,
      };
    } on FormatException {
      return false;
    }
  }

  /// The JSON payload.
  String encode() {
    final candidate = this.candidate;
    return jsonEncode({
      'session': session,
      'type': type.name,
      if (sdp != null) 'sdp': sdp,
      if (candidate != null) ...{
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      },
    });
  }
}
