// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:collection';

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
/// Messages are sent one at a time (each [add] waits for the previous send to
/// complete), which both preserves ordering and provides a natural
/// back-pressure point: when a consumer is slow, its `onSend` futures complete
/// slowly and the queued byte count grows. If the queued (not-yet-sent) bytes
/// would exceed `maxBufferSize`, [add] rejects with [OutboundBufferOverflow]
/// instead of buffering without bound.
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
        _ordered = Queue<_Outbound>();

  final Future<void> Function(List<int> data) _onSend;
  final int _maxBufferSize;
  final Queue<_Outbound> _urgent;
  final Queue<_Outbound> _ordered;

  /// Bytes enqueued but not yet sent.
  int _pendingBytes = 0;

  bool _closed = false;
  bool _pumping = false;
  _Outbound? _inFlight;

  /// Bytes currently queued and waiting to be sent.
  int get pendingBytes => _pendingBytes;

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
  Future<void> add(List<int> data, {bool urgent = false}) {
    _checkOpen();

    final projected = _pendingBytes + data.length;
    if (projected > _maxBufferSize) {
      close();
      throw OutboundBufferOverflow(
        attemptedBytes: projected,
        maxBufferSize: _maxBufferSize,
      );
    }

    _pendingBytes += data.length;
    return _enqueue(urgent ? _urgent : _ordered, _Outbound.single(data));
  }

  /// Enqueue [frames] for sending, in order, as one message.
  ///
  /// Each frame is taken from [frames] and counted in [pendingBytes] only once
  /// the previous one is sent, so the whole message may exceed
  /// `maxBufferSize`. Urgent messages may go between two frames. Returns a
  /// future that completes when the last frame has been sent, or fails with
  /// the first send, or the first frame, that fails.
  Future<void> addAll(Iterable<List<int>> frames) {
    _checkOpen();
    return _enqueue(_ordered, _Outbound.many(frames.iterator));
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

  Future<void> _enqueue(Queue<_Outbound> queue, _Outbound entry) {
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
        queue.removeFirst();
        entry.fail(e, stackTrace);
        continue;
      }

      if (frame == null) {
        queue.removeFirst();
        entry.finish();
        continue;
      }

      if (entry.isSingle) {
        queue.removeFirst();
      } else {
        _pendingBytes += frame.length;
      }

      _inFlight = entry;
      try {
        await _onSend(frame);
        if (entry.isSingle) {
          entry.finish();
        }
      } catch (e, stackTrace) {
        queue.remove(entry);
        entry.fail(e, stackTrace);
      } finally {
        _pendingBytes -= frame.length;
        _inFlight = null;
      }

      // A close while this frame was in flight skipped the rest of it.
      if (_closed) {
        entry.finish();
      }
    }

    _pumping = false;
  }

  /// Drops every message that waits, as sent.
  void _dropQueued() {
    for (final entry in [..._urgent, ..._ordered]) {
      if (identical(entry, _inFlight)) {
        continue;
      }
      _pendingBytes -= entry.queuedBytes;
      entry.finish();
    }
    _urgent.clear();
    _ordered.clear();
  }
}

class _Outbound {
  _Outbound.single(List<int> data)
      : _single = data,
        _frames = null,
        queuedBytes = data.length,
        done = Completer<void>();

  _Outbound.many(Iterator<List<int>> frames)
      : _single = null,
        _frames = frames,
        queuedBytes = 0,
        done = Completer<void>();

  List<int>? _single;
  final Iterator<List<int>>? _frames;

  /// The bytes counted while it waits.
  final int queuedBytes;

  final Completer<void> done;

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

  void finish() {
    if (!done.isCompleted) {
      done.complete();
    }
  }

  void fail(Object error, StackTrace stackTrace) {
    if (!done.isCompleted) {
      done.completeError(error, stackTrace);
    }
  }
}
