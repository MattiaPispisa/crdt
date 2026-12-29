// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:webrtc_interface/webrtc_interface.dart';

import 'fake_webrtc.dart';

/// Two open data channels, each the remote of the other.
(FakeDataChannel, FakeDataChannel) fakeChannelPair() {
  final a = FakeDataChannel(state: RTCDataChannelState.RTCDataChannelOpen);
  final b = FakeDataChannel(state: RTCDataChannelState.RTCDataChannelOpen)
    ..remote = a;
  a.remote = b;
  return (a, b);
}
