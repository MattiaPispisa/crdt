// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';

import 'package:meta/meta.dart';

/// {@template outbound_buffer_overflow}
/// Thrown when an [OutboundQueue] would exceed its byte bound.
///
/// The connection that owns the queue should be torn down when this is raised:
/// a peer that cannot keep up with the outgoing stream is treated as gone. For
/// a CRDT the data is not lost — the peer re-syncs from its version vector on
/// the next handshake.
/// {@endtemplate}
class OutboundBufferOverflow implements Exception {
  /// {@macro outbound_buffer_overflow}
  ///
  /// Constructor
  const OutboundBufferOverflow({
    required this.attemptedBytes,
    required this.maxBufferSize,
  });

  /// The queue size (in bytes) that the rejected message would have produced.
  final int attemptedBytes;

  /// The configured maximum queued bytes.
  final int maxBufferSize;

  @override
  String toString() => 'OutboundBufferOverflow('
      'attempted: $attemptedBytes bytes, max: $maxBufferSize bytes)';
}

/// {@template outbound_queue}
/// A serialized, byte-bounded outbound send queue.
///
/// Messages are sent one at a time, in order; an urgent [add] goes ahead of
/// the messages that wait. If the queued (not-yet-sent) bytes would exceed
/// `maxBufferSize`, [add] and [addAll] reject with [OutboundBufferOverflow]
/// instead of buffering without bound.
///
/// The bound catches a slow consumer only when `onSend` completes once the
/// data has left. A WebSocket send completes at once, so a slow consumer goes
/// unnoticed there.
/// {@endtemplate}
class OutboundQueue {
  /// {@macro outbound_queue}
  ///
  /// Constructor
  ///
  /// [onSend] performs the actual transport write for one message and must
  /// complete when the write is done (or fail on error).
  OutboundQueue({
    required Future<void> Function(List<int> data) onSend,
    required int maxBufferSize,
  })  : _onSend = onSend,
        _maxBufferSize = maxBufferSize,
        _urgent = Queue<_Outbound>(),
        _ordered = Queue<_Outbound>(),
        _uncounted = [];

  // How many [addAll] messages count nothing: the one sent (or about to be)
  // and the next one.
  static const int _uncountedLimit = 2;

  final Future<void> Function(List<int> data) _onSend;
  final int _maxBufferSize;
  final Queue<_Outbound> _urgent;
  final Queue<_Outbound> _ordered;

  /// The first [addAll] messages not yet done, at most [_uncountedLimit].
  /// They count nothing, so a message larger than `maxBufferSize` passes.
  final List<_Outbound> _uncounted;

  /// Bytes of the messages that wait, except [_uncounted].
  int _waitingBytes = 0;

  /// Bytes of the frame in flight.
  int _inFlightBytes = 0;

  bool _closed = false;
  bool _pumping = false;
  _Outbound? _inFlight;

  /// The bytes counted against `maxBufferSize`: the frame in flight and the
  /// messages that wait.
  int get pendingBytes => _inFlightBytes + _waitingBytes;

  /// Whether the queue has been closed (manually or by an overflow).
  bool get isClosed => _closed;

  /// Enqueue [data] for sending.
  ///
  /// Returns a future that completes when this message has been sent (or fails
  /// if the send fails). Throws [OutboundBufferOverflow] synchronously — and
  /// closes the queue — if accepting the message would exceed `maxBufferSize`.
  ///
  /// An [urgent] message goes before every message that waits, right after
  /// the frame in flight.
  Future<void> add(List<int> data, {bool urgent = false}) =>
      offer(data, urgent: urgent).then<void>((_) {});

  /// Like [add]; the result is `false` when a [close] dropped the message.
  @internal
  Future<bool> offer(List<int> data, {bool urgent = false}) {
    _checkOpen();
    _checkBound(data.length);
    _waitingBytes += data.length;
    return _enqueue(urgent ? _urgent : _ordered, _Outbound.single(data));
  }

  /// Enqueues [frames] to send in order, as one message of [size] bytes.
  ///
  /// [frames] is read one frame at a time, after the previous frame is sent,
  /// and only the frame in flight counts in [pendingBytes]. Behind the
  /// message sent and the next one, a message waits counting [size], so a
  /// consumer that stops reading still overflows the queue. A message larger
  /// than `maxBufferSize` passes. An urgent [add] can go between two frames.
  /// The future completes after the last frame is sent, or fails with the
  /// first frame or send that fails. Throws like [add].
  Future<void> addAll(Iterable<List<int>> frames, {required int size}) =>
      offerAll(frames, size: size).then<void>((_) {});

  /// Like [addAll]; the result is `false` when a [close] dropped the message,
  /// or the rest of it.
  @internal
  Future<bool> offerAll(Iterable<List<int>> frames, {required int size}) {
    _checkOpen();
    final entry = _Outbound.many(frames.iterator, size);
    if (_uncounted.length < _uncountedLimit) {
      _uncounted.add(entry);
    } else {
      _checkBound(size);
      _waitingBytes += size;
    }
    return _enqueue(_ordered, entry);
  }

  /// Close the queue. Subsequent [add] calls throw and queued (not-yet-sent)
  /// messages are dropped.
  void close() {
    _closed = true;
    _dropQueued();
  }

  void _checkOpen() {
    if (_closed) {
      throw StateError('OutboundQueue is closed');
    }
  }

  void _checkBound(int size) {
    final projected = pendingBytes + size;
    if (projected > _maxBufferSize) {
      close();
      throw OutboundBufferOverflow(
        attemptedBytes: projected,
        maxBufferSize: _maxBufferSize,
      );
    }
  }

  Future<bool> _enqueue(Queue<_Outbound> queue, _Outbound entry) {
    queue.add(entry);
    if (!_pumping) {
      _pumping = true;
      scheduleMicrotask(() => unawaited(_pump()));
    }
    return entry.done.future;
  }

  Future<void> _pump() async {
    while (!_closed) {
      final queue = _urgent.isNotEmpty
          ? _urgent
          : _ordered.isNotEmpty
              ? _ordered
              : null;
      if (queue == null) {
        break;
      }

      final entry = queue.first;
      final List<int>? frame;
      try {
        frame = entry.next();
      } catch (e, stackTrace) {
        _remove(queue, entry);
        entry.fail(e, stackTrace);
        continue;
      }

      if (frame == null) {
        _remove(queue, entry);
        entry.finish();
        continue;
      }

      if (entry.isSingle) {
        _remove(queue, entry);
      }

      _inFlight = entry;
      _inFlightBytes = frame.length;
      try {
        await _onSend(frame);
        if (entry.isSingle) {
          entry.finish();
        }
      } catch (e, stackTrace) {
        _remove(queue, entry);
        entry.fail(e, stackTrace);
      } finally {
        _inFlightBytes = 0;
        _inFlight = null;
      }

      // A close while this frame was in flight skipped the rest of it.
      if (_closed) {
        entry.finish(sent: false);
      }
    }

    _pumping = false;
  }

  /// Takes [entry] out of [queue] and out of the bytes that wait.
  void _remove(Queue<_Outbound> queue, _Outbound entry) {
    if (!queue.remove(entry)) {
      return;
    }
    if (entry.isSingle) {
      _waitingBytes -= entry.size;
      return;
    }
    if (!_uncounted.remove(entry)) {
      return;
    }

    // The first counted message behind it stops counting.
    for (final next in _ordered) {
      if (!next.isSingle && !_uncounted.contains(next)) {
        _uncounted.add(next);
        _waitingBytes -= next.size;
        break;
      }
    }
  }

  /// Drops every message that waits, as sent.
  void _dropQueued() {
    for (final entry in [..._urgent, ..._ordered]) {
      if (identical(entry, _inFlight)) {
        continue;
      }
      entry.finish(sent: false);
    }
    _urgent.clear();
    _ordered.clear();
    _waitingBytes = 0;
    _uncounted.clear();
  }
}

class _Outbound {
  _Outbound.single(List<int> data)
      : _single = data,
        _frames = null,
        size = data.length,
        done = Completer<bool>();

  _Outbound.many(Iterator<List<int>> frames, this.size)
      : _single = null,
        _frames = frames,
        done = Completer<bool>();

  List<int>? _single;
  final Iterator<List<int>>? _frames;

  /// The bytes counted while it waits.
  final int size;

  final Completer<bool> done;

  bool get isSingle => _frames == null;

  /// The next frame to send, `null` once there is none.
  List<int>? next() {
    final frames = _frames;
    if (frames == null) {
      final single = _single;
      _single = null;
      return single;
    }
    return frames.moveNext() ? frames.current : null;
  }

  void finish({bool sent = true}) {
    if (!done.isCompleted) {
      done.complete(sent);
    }
  }

  void fail(Object error, StackTrace stackTrace) {
    if (!done.isCompleted) {
      done.completeError(error, stackTrace);
    }
  }
}
