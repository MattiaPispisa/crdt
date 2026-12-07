// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:math';
import 'dart:typed_data';

import 'package:crdt_lf_sync/src/common/common/message.dart';
import 'package:crdt_lf_sync/src/common/common/protocol.dart';

/// Splits frames larger than [maxFrameSize] into [FragmentMessage]s.
class Fragmenter {
  /// Throws an [ArgumentError] when [maxFrameSize] is below [minFrameSize].
  Fragmenter({this.maxFrameSize = Protocol.maxFrameSize})
      : _chunkSize = ((maxFrameSize - _headerReserve) ~/ 4) * 3 {
    if (maxFrameSize < minFrameSize) {
      throw ArgumentError.value(
        maxFrameSize,
        'maxFrameSize',
        '[Fragmenter] must be at least $minFrameSize bytes',
      );
    }
  }

  /// The smallest [maxFrameSize] accepted.
  static const int minFrameSize = 1024;

  // Room for the JSON fields of a fragment around the base64 data.
  static const int _headerReserve = 256;

  /// The largest frame sent as is.
  final int maxFrameSize;

  final int _chunkSize;
  int _nextMessageId = 0;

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
}

/// Thrown by [FragmentReassembler.add] for a fragment it drops, together
/// with the rest of its message.
class FragmentReassemblyException implements Exception {
  /// Constructor
  const FragmentReassemblyException(this.messageId, this.message);

  /// The id of the dropped message.
  final int messageId;

  /// What went wrong.
  final String message;

  @override
  String toString() => 'FragmentReassemblyException: $message';
}

/// Joins [FragmentMessage]s back into whole frames, per message id.
class FragmentReassembler {
  /// Holds at most [maxMessageSize] bytes of unfinished messages.
  FragmentReassembler({this.maxMessageSize = Protocol.maxMessageSize})
      : _pending = {};

  /// The most unfinished messages held at once.
  static const int maxPendingMessages = 32;

  /// The most bytes held for unfinished messages, all together.
  final int maxMessageSize;

  final Map<int, _PendingMessage> _pending;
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
  /// [maxMessageSize], or one more than [maxPendingMessages].
  List<int>? add(FragmentMessage fragment) {
    final id = fragment.messageId;
    final pending = _pending[id];

    if (fragment.count < 1 ||
        fragment.index < 0 ||
        fragment.index >= fragment.count) {
      _fail(id, 'malformed fragment $fragment');
    }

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
      _fail(id, 'message $id is larger than $maxMessageSize bytes');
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

  Never _fail(int messageId, String reason) {
    _drop(messageId);
    throw FragmentReassemblyException(
      messageId,
      '[FragmentReassembler] $reason',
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
