// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'package:crdt_lf_sync/src/common/common/codec.dart';
import 'package:crdt_lf_sync/src/common/common/message.dart';
import 'package:crdt_lf_sync/src/common/common/outbound_queue.dart';
import 'package:crdt_lf_sync/src/common/common/protocol.dart';

/// The first message of a side, which says whether the side joins
/// [FragmentMessage]s.
abstract interface class OpeningMessage {
  /// Whether the sender joins [FragmentMessage]s.
  bool get acceptsFragments;
}

/// Splits frames larger than [maxFrameSize] into [FragmentMessage]s.
class Fragmenter {
  /// Throws an [ArgumentError] when [maxFrameSize] is below [minFrameSize].
  Fragmenter({this.maxFrameSize = Protocol.maxFrameSize})
      : _chunkSize = ((maxFrameSize - _headerReserve) ~/ 4) * 3 {
    checkMaxFrameSize(maxFrameSize);
  }

  /// The smallest [maxFrameSize] accepted.
  static const int minFrameSize = 1024;

  /// Throws an [ArgumentError] when [maxFrameSize] is below [minFrameSize].
  static void checkMaxFrameSize(int maxFrameSize) {
    if (maxFrameSize < minFrameSize) {
      throw ArgumentError.value(
        maxFrameSize,
        'maxFrameSize',
        '[Fragmenter] must be at least $minFrameSize bytes',
      );
    }
  }

  // Room for the JSON fields of a fragment around the base64 data.
  static const int _headerReserve = 256;

  /// The largest frame sent as is.
  final int maxFrameSize;

  final int _chunkSize;
  int _nextMessageId = 0;
  bool? _codecEncodesFragments;

  /// Whether [frame] can be sent as is.
  bool fits(List<int> frame) => frame.length <= maxFrameSize;

  /// The fragments of [frame], under a new message id.
  ///
  /// Each fragment, JSON-encoded, is at most [maxFrameSize] bytes.
  Iterable<FragmentMessage> split(List<int> frame) {
    final messageId = _nextMessageId++;
    final count = max(1, (frame.length + _chunkSize - 1) ~/ _chunkSize);
    return Iterable.generate(count, (index) {
      final start = index * _chunkSize;
      return FragmentMessage(
        messageId: messageId,
        index: index,
        count: count,
        data: frame.sublist(start, min(start + _chunkSize, frame.length)),
      );
    });
  }

  /// Queues [frame], the encoded [message], on [queue].
  ///
  /// A frame that does not [fits] goes as fragments encoded by [codec] when
  /// [peerAcceptsFragments] and [codec] encodes a [FragmentMessage], else
  /// whole. A ping or a pong is urgent.
  Future<void> enqueue(
    OutboundQueue queue, {
    required Message message,
    required List<int> frame,
    required MessageCodec<Message> codec,
    required bool peerAcceptsFragments,
  }) {
    if (peerAcceptsFragments && !fits(frame) && _encodesFragments(codec)) {
      return queue.addAll(
        split(frame).map(
          (fragment) =>
              codec.encode(fragment) ??
              (throw StateError(
                '[Fragmenter] the message codec cannot encode $fragment',
              )),
        ),
        size: frame.length,
      );
    }

    // Only ping and pong skip the line: every other message keeps the order
    // the protocols rely on.
    return queue.add(
      frame,
      urgent:
          message.type == MessageType.ping || message.type == MessageType.pong,
    );
  }

  bool _encodesFragments(MessageCodec<Message> codec) {
    return _codecEncodesFragments ??= () {
      try {
        return codec.encode(
              const FragmentMessage(messageId: 0, index: 0, count: 1, data: []),
            ) !=
            null;
      } catch (_) {
        return false;
      }
    }();
  }
}

/// A fragmented message dropped while it was joined: its fragments were
/// malformed or out of order, or it grew past `maxMessageSize`.
class FragmentReassemblyException implements Exception {
  /// Reports the dropped message [messageId] and why.
  const FragmentReassemblyException(
    this.messageId,
    this.message, {
    this.tooLarge = false,
  });

  /// The id of the dropped message.
  final int messageId;

  /// What went wrong.
  final String message;

  /// Whether the message grew past `maxMessageSize`.
  final bool tooLarge;

  @override
  String toString() => 'FragmentReassemblyException: $message';
}

/// Joins [FragmentMessage]s back into whole frames, per message id.
class FragmentReassembler {
  /// Holds at most [maxMessageSize] bytes of unfinished messages.
  FragmentReassembler({this.maxMessageSize = Protocol.maxMessageSize})
      : _pending = {},
        _dropped = LinkedHashSet<int>();

  /// The most unfinished messages held at once.
  static const int maxPendingMessages = 32;

  /// The most bytes held for unfinished messages, all together.
  final int maxMessageSize;

  final Map<int, _PendingMessage> _pending;

  // Ids of dropped messages whose last fragment has not arrived yet.
  final LinkedHashSet<int> _dropped;
  int _pendingBytes = 0;

  /// The bytes held for unfinished messages.
  int get pendingBytes => _pendingBytes;

  /// The number of unfinished messages.
  int get pendingMessages => _pending.length;

  /// Adds [fragment], and returns the whole frame once its last fragment
  /// arrives, `null` before.
  ///
  /// Throws a [FragmentReassemblyException], and drops the message, for a
  /// fragment out of order, a malformed one, a message that grows past
  /// [maxMessageSize], or one more than [maxPendingMessages]. The later
  /// fragments of a dropped message return `null`.
  List<int>? add(FragmentMessage fragment) {
    final id = fragment.messageId;
    final pending = _pending[id];

    if (fragment.count < 1 ||
        fragment.index < 0 ||
        fragment.index >= fragment.count) {
      _fail(id, 'malformed fragment $fragment');
    }

    if (fragment.index > 0 && pending == null && _dropped.contains(id)) {
      if (fragment.isLast) {
        _dropped.remove(id);
      }
      return null;
    }
    _dropped.remove(id);

    if (fragment.index == 0) {
      if (pending != null) {
        _fail(id, 'message $id restarted before its last fragment');
      }
      if (_pending.length >= maxPendingMessages) {
        _fail(id, 'more than $maxPendingMessages messages in reassembly');
      }
    } else if (pending == null ||
        pending.count != fragment.count ||
        pending.nextIndex != fragment.index) {
      _fail(id, 'fragment out of order $fragment');
    }

    if (_pendingBytes + fragment.data.length > maxMessageSize) {
      _fail(
        id,
        'message $id is larger than $maxMessageSize bytes',
        tooLarge: true,
      );
    }

    final message = pending ?? _PendingMessage(fragment.count);
    _pending[id] = message;
    message.add(fragment.data);
    _pendingBytes += fragment.data.length;

    if (!fragment.isLast) {
      return null;
    }

    _drop(id);
    return message.bytes.takeBytes();
  }

  /// Adds [fragment] like [add], and decodes the whole frame with [codec].
  ///
  /// Returns `null` while the message is incomplete, else the whole frame and
  /// its message, `null` when [codec] cannot read it. Throws like [add], and
  /// for a whole frame that is a fragment again.
  ({List<int> frame, Message? message})? join(
    FragmentMessage fragment,
    MessageCodec<Message> codec,
  ) {
    final frame = add(fragment);
    if (frame == null) {
      return null;
    }

    Message? message;
    try {
      message = codec.decode(frame);
    } catch (_) {
      message = null;
    }

    if (message is FragmentMessage) {
      throw FragmentReassemblyException(
        fragment.messageId,
        '[FragmentReassembler] message ${fragment.messageId} '
        'is a fragment again',
      );
    }

    return (frame: frame, message: message);
  }

  Never _fail(int messageId, String reason, {bool tooLarge = false}) {
    _drop(messageId);
    if (_dropped.length >= maxPendingMessages) {
      _dropped.remove(_dropped.first);
    }
    _dropped.add(messageId);
    throw FragmentReassemblyException(
      messageId,
      '[FragmentReassembler] $reason',
      tooLarge: tooLarge,
    );
  }

  void _drop(int messageId) {
    final message = _pending.remove(messageId);
    if (message != null) {
      _pendingBytes -= message.bytes.length;
    }
  }
}

class _PendingMessage {
  _PendingMessage(this.count) : bytes = BytesBuilder(copy: false);

  final int count;
  final BytesBuilder bytes;
  int nextIndex = 0;

  void add(List<int> data) {
    bytes.add(data);
    nextIndex++;
  }
}
