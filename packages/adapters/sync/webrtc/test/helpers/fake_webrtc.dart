// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/fake.dart';
import 'package:webrtc_interface/webrtc_interface.dart';

import 'fake_signaling.dart' show zoneProbe;

/// The stack trace of every error the fake platform throws.
final platformStack = StackTrace.fromString('platform stack');

/// Calls [callback] in the root zone, as `dart_webrtc` does.
void _inRoot<T>(void Function(T)? callback, T value) {
  if (callback != null) {
    Zone.root.runUnary<void, T>((v) => callback(v), value);
  }
}

/// An [RTCDataChannel] driven by the test, or linked to a [remote] one.
class FakeDataChannel extends Fake implements RTCDataChannel {
  FakeDataChannel({
    this.label = 'crdt_lf',
    this.log,
    RTCDataChannelState this.state =
        RTCDataChannelState.RTCDataChannelConnecting,
  })  : _states = StreamController<RTCDataChannelState>.broadcast(sync: true),
        _messages =
            StreamController<RTCDataChannelMessage>.broadcast(sync: true),
        sent = [] {
    stateChangeStream = _states.stream;
    messageStream = _messages.stream;
  }

  final StreamController<RTCDataChannelState> _states;
  final StreamController<RTCDataChannelMessage> _messages;

  /// Shared event log, also written by [FakePeerConnection].
  final List<String>? log;

  @override
  final String label;

  @override
  RTCDataChannelState? state;

  @override
  int? bufferedAmount = 0;

  /// When set, [getBufferedAmount] returns it and [bufferedAmount] is a
  /// stale cache, as on `flutter_webrtc` native.
  int? liveBufferedAmount;

  @override
  int? get bufferedAmountLowThreshold => _threshold;

  @override
  set bufferedAmountLowThreshold(int? value) {
    _threshold = value;
    thresholdZone = Zone.current[zoneProbe];
  }

  int? _threshold;

  /// The [zoneProbe] of the zone that set [bufferedAmountLowThreshold].
  Object? thresholdZone;

  @override
  void Function(int currentAmount)? onBufferedAmountLow;

  /// Throws like the `webrtc_interface` default, unless
  /// [liveBufferedAmount] is set.
  @override
  Future<int> getBufferedAmount() {
    final live = liveBufferedAmount;
    if (live == null) {
      throw UnimplementedError();
    }
    return Future.value(live);
  }

  @override
  late Stream<RTCDataChannelState> stateChangeStream;

  @override
  late Stream<RTCDataChannelMessage> messageStream;

  /// The other end, which receives what this one sends.
  FakeDataChannel? remote;

  /// The payloads of every successful [send].
  final List<Uint8List> sent;

  /// Thrown synchronously by [send], when set.
  Object? sendError;

  /// When `true`, [send] adds to [bufferedAmount] until [drain].
  bool buffers = false;

  /// When `true`, [close] never reaches the closed state.
  bool closesSilently = false;

  /// When `true`, the closed state fires inside [close], as on
  /// `flutter_webrtc` native.
  bool closesInline = false;

  /// When set, the future of [close] ends with it.
  Future<void>? closeGate;

  int closeCalls = 0;

  /// Moves to [next] and emits it.
  void setState(RTCDataChannelState next) {
    state = next;
    _states.add(next);
  }

  /// Delivers [bytes] as a binary message.
  void receive(List<int> bytes) => _messages
      .add(RTCDataChannelMessage.fromBinary(Uint8List.fromList(bytes)));

  /// Delivers [text] as a text message.
  void receiveText(String text) => _messages.add(RTCDataChannelMessage(text));

  /// Emits [error] on the message stream.
  void receiveError(Object error) => _messages.addError(error);

  /// Sets [bufferedAmount] to [amount] and fires `onBufferedAmountLow` if it
  /// crossed the threshold.
  void drain(int amount, {bool fire = true}) {
    bufferedAmount = amount;
    if (fire && amount <= (bufferedAmountLowThreshold ?? 0)) {
      _inRoot(onBufferedAmountLow, amount);
    }
  }

  @override
  Future<void> send(RTCDataChannelMessage message) {
    final error = sendError;
    if (error != null) {
      // A platform error need not be a Dart error.
      Error.throwWithStackTrace(error, platformStack);
    }
    if (state != RTCDataChannelState.RTCDataChannelOpen) {
      throw StateError('the data channel is not open: $state');
    }
    final bytes = message.binary;
    sent.add(bytes);
    if (buffers) {
      bufferedAmount = (bufferedAmount ?? 0) + bytes.length;
    }
    final remote = this.remote;
    if (remote != null) {
      Timer.run(() {
        if (remote.state == RTCDataChannelState.RTCDataChannelOpen) {
          remote.receive(bytes);
        }
      });
    }
    return Future.value();
  }

  @override
  Future<void> close() {
    closeCalls++;
    log?.add('close channel $label');
    if (!closesSilently) {
      if (closesInline) {
        _closeBothEnds();
      } else {
        // `state` keeps reading open until the event, as in `dart_webrtc`.
        Timer.run(_closeBothEnds);
      }
    }
    return closeGate ?? Future.value();
  }

  void _closeBothEnds() {
    for (final channel in [this, remote].nonNulls) {
      if (channel.state != RTCDataChannelState.RTCDataChannelClosed) {
        channel.log?.add('channel ${channel.label} closed');
        channel.setState(RTCDataChannelState.RTCDataChannelClosed);
      }
    }
  }
}

/// Creates [FakePeerConnection]s that connect to each other.
class FakeRtc {
  FakeRtc()
      : created = [],
        configurations = [],
        log = [],
        _bySdp = {};

  final List<FakePeerConnection> created;
  final List<Map<String, dynamic>> configurations;

  /// The closes, in order, of channels and peer connections.
  final List<String> log;
  final Map<String, FakePeerConnection> _bySdp;

  /// When `false`, peer connections never connect.
  bool connects = true;

  /// The candidates each peer connection gathers.
  int candidates = 2;

  /// When `true`, a candidate with no text ends the gathering, as some
  /// platforms report it.
  bool endOfCandidates = false;

  /// When `true`, candidates fire inside `setLocalDescription`.
  bool syncCandidates = false;

  /// Thrown by [create], when set.
  Object? createError;

  /// Awaited by [create] before it returns, when set.
  Future<void>? createGate;

  /// Awaited by `createDataChannel` before it returns, when set.
  Future<void>? channelGate;

  /// Thrown by `setRemoteDescription`, when set.
  Object? remoteDescriptionError;

  /// Thrown by `setRemoteDescription` of an answer, when set.
  Error? answerError;

  /// Thrown by `addCandidate` of [refusedCandidate], when set.
  Object? candidateError;

  /// The text of the candidate that [candidateError] refuses.
  String? refusedCandidate;

  /// Awaited by `addCandidate` of [refusedCandidate], when set.
  Future<void>? refusedCandidateGate;

  /// When `true`, the accepted side gets a second data channel too.
  bool extraChannel = false;

  /// The data channels the accepted side got.
  final List<FakeDataChannel> accepted = [];

  /// Like `createPeerConnection`.
  Future<RTCPeerConnection> create(Map<String, dynamic> configuration) async {
    await Future<void>.delayed(Duration.zero);
    final error = createError;
    if (error != null) {
      Error.throwWithStackTrace(error, platformStack);
    }
    await createGate;
    configurations.add(configuration);
    final connection = FakePeerConnection._(this, created.length);
    created.add(connection);
    return connection;
  }
}

/// An [RTCPeerConnection] that connects to the one whose description it
/// gets, once both have each other's description and a candidate.
class FakePeerConnection extends Fake implements RTCPeerConnection {
  FakePeerConnection._(this._rtc, this.index)
      : channels = [],
        channelInits = [],
        addedCandidates = [];

  final FakeRtc _rtc;
  final int index;
  final List<FakeDataChannel> channels;
  final List<RTCDataChannelInit> channelInits;
  final List<RTCIceCandidate> addedCandidates;
  RTCSessionDescription? local;
  RTCSessionDescription? remote;
  FakePeerConnection? _peer;
  bool _connected = false;
  bool closed = false;
  int disposeCalls = 0;
  final Completer<void> _whenClosed = Completer<void>();

  /// Completes on the first [close].
  Future<void> get whenClosed => _whenClosed.future;

  @override
  RTCPeerConnectionState? connectionState;

  @override
  void Function(RTCIceCandidate candidate)? onIceCandidate;

  @override
  void Function(RTCPeerConnectionState state)? onConnectionState;

  @override
  void Function(RTCDataChannel channel)? onDataChannel;

  /// Moves to [state] and fires `onConnectionState`.
  void setConnectionState(RTCPeerConnectionState state) {
    connectionState = state;
    _inRoot(onConnectionState, state);
  }

  @override
  Future<RTCDataChannel> createDataChannel(
    String label,
    RTCDataChannelInit dataChannelDict,
  ) async {
    channelInits.add(dataChannelDict);
    await _rtc.channelGate;
    final channel = FakeDataChannel(label: '$label#$index', log: _rtc.log);
    channels.add(channel);
    return channel;
  }

  @override
  Future<RTCSessionDescription> createOffer([
    Map<String, dynamic>? constraints,
  ]) async =>
      RTCSessionDescription('sdp-offer-$index', 'offer');

  @override
  Future<RTCSessionDescription> createAnswer([
    Map<String, dynamic>? constraints,
  ]) async {
    if (remote == null) {
      throw StateError('no remote description');
    }
    return RTCSessionDescription('sdp-answer-$index', 'answer');
  }

  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {
    local = description;
    _rtc._bySdp[description.sdp!] = this;
    void gather() {
      for (var i = 0; i < _rtc.candidates; i++) {
        _inRoot(onIceCandidate, RTCIceCandidate('candidate:$index:$i', '0', 0));
      }
      if (_rtc.endOfCandidates) {
        _inRoot(onIceCandidate, RTCIceCandidate(null, '0', 0));
      }
    }

    if (_rtc.syncCandidates) {
      gather();
    } else {
      Timer.run(gather);
    }
  }

  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {
    final error = description.type == 'answer'
        ? _rtc.answerError ?? _rtc.remoteDescriptionError
        : _rtc.remoteDescriptionError;
    if (error != null) {
      Error.throwWithStackTrace(error, platformStack);
    }
    if (remote != null) {
      throw StateError('a second remote description');
    }
    remote = description;
    _peer = _rtc._bySdp[description.sdp!];
    _maybeConnect();
  }

  @override
  Future<void> addCandidate(RTCIceCandidate candidate) async {
    if (remote == null) {
      throw StateError('addCandidate before the remote description');
    }
    final error = _rtc.candidateError;
    if (error != null && candidate.candidate == _rtc.refusedCandidate) {
      await _rtc.refusedCandidateGate;
      Error.throwWithStackTrace(error, platformStack);
    }
    addedCandidates.add(candidate);
    _maybeConnect();
  }

  bool get _ready =>
      local != null &&
      remote != null &&
      (addedCandidates.isNotEmpty || _rtc.candidates == 0);

  void _maybeConnect() {
    final peer = _peer;
    if (!_rtc.connects ||
        peer == null ||
        _connected ||
        closed ||
        !_ready ||
        !peer._ready) {
      return;
    }
    _connected = peer._connected = true;
    final offerer = local!.type == 'offer' ? this : peer;
    final answerer = identical(offerer, this) ? peer : this;
    for (final channel in offerer.channels) {
      final mirror = FakeDataChannel(
        label: 'remote ${channel.label}',
        log: _rtc.log,
      )..remote = channel;
      channel.remote = mirror;
      answerer.channels.add(mirror);
      _rtc.accepted.add(mirror);
      Timer.run(() {
        _inRoot(answerer.onDataChannel, mirror);
        if (_rtc.extraChannel) {
          final extra = FakeDataChannel(label: 'extra', log: _rtc.log);
          _rtc.accepted.add(extra);
          _inRoot(answerer.onDataChannel, extra);
        }
        Timer.run(() {
          channel.setState(RTCDataChannelState.RTCDataChannelOpen);
          mirror.setState(RTCDataChannelState.RTCDataChannelOpen);
        });
      });
    }
  }

  @override
  Future<void> close() async {
    _rtc.log.add('close pc $index');
    closed = true;
    if (!_whenClosed.isCompleted) {
      _whenClosed.complete();
    }
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

/// The JSON of a signaling payload.
Map<String, dynamic> signalOf(String payload) =>
    jsonDecode(payload) as Map<String, dynamic>;
