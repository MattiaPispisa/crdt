// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('browser')
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dart_webrtc/dart_webrtc.dart';
import 'package:test/test.dart';

/// No ICE servers, so the test runs offline. `dart_test.yaml` turns the
/// mDNS host candidates off: with them, ICE never connects in the test
/// Chrome.
const _offline = <String, dynamic>{'iceServers': <Object>[]};

const _timeout = Duration(seconds: 15);

void main() {
  late _Pair pair;

  setUp(() async {
    pair = await _Pair.open(_offline);
    addTearDown(pair.close);
  });

  test('a reliable ordered binary channel opens offline', () {
    expect(pair.channelA.state, RTCDataChannelState.RTCDataChannelOpen);
    expect(pair.channelB.state, RTCDataChannelState.RTCDataChannelOpen);
  });

  test('binary messages go both ways, in order and intact', () async {
    final sizes = [1, 100, 16 * 1024, 64 * 1024, 7];
    for (var i = 0; i < sizes.length; i++) {
      await pair.channelA.send(_binary(sizes[i], i));
      await pair.channelB.send(_binary(sizes[i], i + 100));
    }

    await pair.waitFor(() => pair.inboxA.length == sizes.length);
    await pair.waitFor(() => pair.inboxB.length == sizes.length);
    for (var i = 0; i < sizes.length; i++) {
      expect(pair.inboxB[i], _pattern(sizes[i], i));
      expect(pair.inboxA[i], _pattern(sizes[i], i + 100));
    }
  });

  test('closing the channel delivers the buffered messages first', () async {
    const count = 16;
    for (var i = 0; i < count; i++) {
      await pair.channelA.send(_binary(64 * 1024, i));
    }
    final closedB = pair.closed(pair.channelB);
    final closedA = pair.closed(pair.channelA);

    await pair.channelA.close();
    await closedB.timeout(_timeout);
    await closedA.timeout(_timeout);

    expect(pair.inboxB, hasLength(count));
    for (var i = 0; i < count; i++) {
      expect(pair.inboxB[i], _pattern(64 * 1024, i));
    }
  });
}

RTCDataChannelMessage _binary(int size, int seed) =>
    RTCDataChannelMessage.fromBinary(_pattern(size, seed));

Uint8List _pattern(int size, int seed) {
  final bytes = Uint8List(size);
  for (var i = 0; i < size; i++) {
    bytes[i] = (i * 31 + seed) & 0xff;
  }
  return bytes;
}

/// Two peer connections in one page, with the signaling in memory.
class _Pair {
  _Pair._(this.a, this.b);

  final RTCPeerConnection a;
  final RTCPeerConnection b;
  late final RTCDataChannel channelA;
  late final RTCDataChannel channelB;
  final List<Uint8List> inboxA = [];
  final List<Uint8List> inboxB = [];

  static Future<_Pair> open(Map<String, dynamic> configuration) async {
    final pair = _Pair._(
      await createPeerConnection(configuration),
      await createPeerConnection(configuration),
    );
    try {
      await pair._connect();
    } catch (_) {
      await pair.a.close();
      await pair.b.close();
      rethrow;
    }
    return pair;
  }

  Future<void> _connect() async {
    // A candidate needs the remote description first: it waits until then.
    final forA = _Candidates(a);
    final forB = _Candidates(b);
    a.onIceCandidate = forB.add;
    b.onIceCandidate = forA.add;

    final remote = Completer<RTCDataChannel>();
    b.onDataChannel = (channel) {
      // The streams are sync broadcast: a late listener misses messages.
      channel.messageStream.listen((m) => inboxB.add(m.binary));
      remote.complete(channel);
    };

    channelA = await a.createDataChannel(
      'crdt',
      RTCDataChannelInit()
        ..ordered = true
        ..binaryType = 'binary',
    );
    channelA.messageStream.listen((m) => inboxA.add(m.binary));
    final openA = _opened(channelA);

    final offer = await a.createOffer();
    await a.setLocalDescription(offer);
    await b.setRemoteDescription(offer);
    await forB.release();
    final answer = await b.createAnswer();
    await b.setLocalDescription(answer);
    await a.setRemoteDescription(answer);
    await forA.release();

    channelB = await remote.future.timeout(_timeout);
    await openA.timeout(_timeout);
    // The remote channel is still connecting inside `onDataChannel`.
    await _opened(channelB).timeout(_timeout);
  }

  Future<void> _opened(RTCDataChannel channel) =>
      _reaches(channel, RTCDataChannelState.RTCDataChannelOpen);

  Future<void> closed(RTCDataChannel channel) =>
      _reaches(channel, RTCDataChannelState.RTCDataChannelClosed);

  Future<void> _reaches(RTCDataChannel channel, RTCDataChannelState state) {
    if (channel.state == state) {
      return Future.value();
    }
    return channel.stateChangeStream.firstWhere((s) => s == state);
  }

  Future<void> waitFor(bool Function() done) async {
    final end = DateTime.now().add(_timeout);
    while (!done()) {
      if (DateTime.now().isAfter(end)) {
        throw TimeoutException('[_Pair] waitFor', _timeout);
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  /// Closes the channel, waits until both sides see it closed, then closes
  /// both peer connections: `close()` on a peer connection alone leaves the
  /// remote one `connected`.
  Future<void> close() async {
    final closedA = closed(channelA);
    final closedB = closed(channelB);
    await channelA.close();
    await closedA.timeout(_timeout);
    await closedB.timeout(_timeout);
    await a.close();
    await b.close();
  }
}

/// The ICE candidates for [connection], held until it has a remote
/// description.
class _Candidates {
  _Candidates(this.connection);

  final RTCPeerConnection connection;
  final List<RTCIceCandidate> _pending = [];
  bool _released = false;

  void add(RTCIceCandidate candidate) {
    if (_released) {
      unawaited(connection.addCandidate(candidate));
    } else {
      _pending.add(candidate);
    }
  }

  Future<void> release() async {
    _released = true;
    for (final candidate in _pending) {
      await connection.addCandidate(candidate);
    }
    _pending.clear();
  }
}
