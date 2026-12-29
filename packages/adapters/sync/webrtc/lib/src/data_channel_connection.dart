// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crdt_lf_sync/transport.dart' show TransportConnection;
import 'package:crdt_webrtc_sync/src/webrtc_strings.dart';
import 'package:meta/meta.dart';
import 'package:webrtc_interface/webrtc_interface.dart'
    show RTCDataChannel, RTCDataChannelMessage, RTCDataChannelState;

/// Throws an [ArgumentError] unless `0 <= low < high`.
void checkBufferThresholds({required int high, required int low}) {
  if (low < 0 || high <= low) {
    throw ArgumentError(
      '[DataChannelConnection] needs 0 <= bufferedAmountLowThreshold '
      '($low) < maxBufferedAmount ($high).',
    );
  }
}

/// The data channel refused to send a message.
class DataChannelSendException extends StateError {
  /// Records the failure of a send with [cause].
  DataChannelSendException(this.cause) : super(WebRtcStrings.sendFailed(cause));

  /// What the platform threw; in a browser it can be a JavaScript object.
  final Object cause;
}

/// A [TransportConnection] over an [RTCDataChannel], one binary message per
/// frame.
///
/// A frame must fit in one message of the channel: at most 256 KiB on
/// Chrome. Sends wait while the channel buffers too much, so a fast sender
/// never overflows it.
class DataChannelConnection implements TransportConnection {
  /// Sends and receives on [channel] once [start] runs.
  ///
  /// A send waits while the channel buffers more than [maxBufferedAmount]
  /// bytes, until the buffer drops to [bufferedAmountLowThreshold].
  /// [close] waits up to [closeTimeout] for the channel to close.
  DataChannelConnection(
    RTCDataChannel channel, {
    int maxBufferedAmount = defaultMaxBufferedAmount,
    int bufferedAmountLowThreshold = defaultBufferedAmountLowThreshold,
    Duration closeTimeout = defaultCloseTimeout,
  })  : _channel = channel,
        _high = maxBufferedAmount,
        _low = bufferedAmountLowThreshold,
        _closeTimeout = closeTimeout,
        _zone = Zone.current,
        _incoming = StreamController<List<int>>(),
        _opened = Completer<void>(),
        _done = Completer<void>(),
        _sending = Future<void>.value() {
    checkBufferThresholds(high: maxBufferedAmount, low: _low);
    _opened.future.ignore();
  }

  /// The default `maxBufferedAmount`: 1 MiB.
  static const int defaultMaxBufferedAmount = 1024 * 1024;

  /// The default `bufferedAmountLowThreshold`: 256 KiB.
  static const int defaultBufferedAmountLowThreshold = 256 * 1024;

  /// The default `closeTimeout`.
  static const Duration defaultCloseTimeout = Duration(seconds: 2);

  // Wakes a waiting send even if the platform misses `onBufferedAmountLow`.
  static const Duration _drainRecheck = Duration(milliseconds: 250);

  final RTCDataChannel _channel;
  final int _high;
  final int _low;
  final Duration _closeTimeout;
  final Zone _zone;
  final StreamController<List<int>> _incoming;
  final Completer<void> _opened;
  final Completer<void> _done;
  Future<void> _sending;
  Completer<void>? _drain;
  StreamSubscription<RTCDataChannelMessage>? _messages;
  StreamSubscription<RTCDataChannelState>? _states;
  Future<void>? _closing;
  bool _started = false;
  bool _open = false;
  bool _ended = false;

  /// Completes once the channel is open; fails if it closes first.
  Future<void> get opened => _opened.future;

  /// Completes once the channel is closed.
  Future<void> get done => _done.future;

  /// One event per message, kept until listened to; ends when the channel
  /// closes. An error before the end says why the connection fails.
  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  bool get isConnected => _open && _closing == null && !_ended;

  /// Listens to the channel. Call it at once, in the event that hands the
  /// channel over: the channel drops the messages nobody listens to.
  void start() {
    if (_started) {
      throw StateError('[DataChannelConnection] start() runs once.');
    }
    _started = true;
    _zone.run(() {
      _channel
        ..bufferedAmountLowThreshold = _low
        ..onBufferedAmountLow =
            _zone.bindUnaryCallbackGuarded((int _) => _wakeSender());
      _messages = _channel.messageStream.listen(
        _onMessage,
        onError: _onError,
      );
      _states = _channel.stateChangeStream.listen(_onState);
    });
    _onState(_channel.state);
  }

  /// Sends [data] as one binary message, after the earlier sends, once the
  /// channel buffer has room.
  ///
  /// Fails with a [StateError] before [start] or once the channel is closed,
  /// and with a [DataChannelSendException] when the platform refuses the
  /// message.
  @override
  Future<void> send(List<int> data) {
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    final sent = _sending.then((_) => _send(bytes));
    _sending = sent.then((_) {}, onError: (Object _) {});
    return sent;
  }

  /// Closes the channel and waits until it is closed, at most
  /// `closeTimeout`.
  @override
  Future<void> close() => _closing ??= _close();

  /// Adds [error] to [incoming], unless it has ended.
  @internal
  void reportError(Object error, StackTrace stackTrace) =>
      _onError(error, stackTrace);

  Future<void> _send(Uint8List bytes) async {
    _checkSendable();
    if (!_open) {
      await _opened.future;
    }
    while (true) {
      _checkSendable();
      final buffered = await _bufferedAmount();
      _checkSendable();
      if (buffered <= _low || buffered + bytes.length <= _high) {
        break;
      }
      await _waitForDrain();
    }
    try {
      await _channel.send(RTCDataChannelMessage.fromBinary(bytes));
    } catch (error, stackTrace) {
      // A leaving peer fails the send before the channel reads closed: in the
      // browser `state` stays open while it closes.
      await _done.future.timeout(_closeTimeout, onTimeout: () {});
      _checkSendable();
      // The platform may throw a non-Dart object, synchronously.
      Error.throwWithStackTrace(DataChannelSendException(error), stackTrace);
    }
  }

  // On flutter_webrtc native, the `bufferedAmount` getter is a cache that
  // only events update: read the live value.
  Future<int> _bufferedAmount() async {
    try {
      return await _channel.getBufferedAmount();
    } catch (_) {
      // The `webrtc_interface` default throws.
      return _channel.bufferedAmount ?? 0;
    }
  }

  void _checkSendable() {
    if (!_started) {
      throw StateError('[DataChannelConnection] call start() first.');
    }
    if (_closing != null || _ended) {
      throw StateError(WebRtcStrings.channelClosed);
    }
  }

  Future<void> _waitForDrain() {
    final drain = _drain ??= Completer<void>();
    return drain.future.timeout(_drainRecheck, onTimeout: () {});
  }

  void _wakeSender() {
    final drain = _drain;
    _drain = null;
    drain?.complete();
  }

  void _onMessage(RTCDataChannelMessage message) {
    if (_incoming.isClosed) {
      return;
    }
    _incoming
        .add(message.isBinary ? message.binary : utf8.encode(message.text));
  }

  void _onError(Object error, StackTrace stackTrace) {
    if (!_incoming.isClosed) {
      _incoming.addError(error, stackTrace);
    }
  }

  void _onState(RTCDataChannelState? state) {
    switch (state) {
      case RTCDataChannelState.RTCDataChannelOpen:
        if (_ended) {
          return;
        }
        _open = true;
        if (!_opened.isCompleted) {
          _opened.complete();
        }
      case RTCDataChannelState.RTCDataChannelClosed:
        _end();
      case RTCDataChannelState.RTCDataChannelConnecting ||
            RTCDataChannelState.RTCDataChannelClosing ||
            null:
        break;
    }
  }

  Future<void> _close() async {
    _wakeSender();
    _failOpened();
    if (_ended) {
      return;
    }
    await _closeChannel().timeout(_closeTimeout, onTimeout: () {});
    _end();
  }

  Future<void> _closeChannel() async {
    try {
      await _channel.close();
    } catch (_) {
      // Closed anyway in [_close].
    }
    // `state` may still read open right after `close()`: wait for the event.
    if (_started && !_ended) {
      await _done.future;
    }
  }

  void _end() {
    if (_ended) {
      return;
    }
    _ended = true;
    _open = false;
    _failOpened();
    _wakeSender();
    _channel.onBufferedAmountLow = null;
    unawaited(_messages?.cancel());
    unawaited(_states?.cancel());
    // Not awaited: it completes only once a listener takes the done event.
    unawaited(_incoming.close());
    _done.complete();
  }

  void _failOpened() {
    if (!_opened.isCompleted) {
      _opened.completeError(
        StateError(WebRtcStrings.channelNeverOpened),
      );
    }
  }
}
