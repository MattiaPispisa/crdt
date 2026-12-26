// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'package:crdt_lf_sync/src/common/common/protocol.dart';

const int _messageIdOffset = 4;
const int _indexOffset = 8;
const int _countOffset = 12;
const int _maxUint32 = 0xFFFFFFFF;

/// Splits a frame into binary fragments of at most [maxFrameSize] bytes.
///
/// A fragment is a header, then a piece of the frame. The integers are
/// unsigned, 32 bits, big-endian.
///
/// | Offset | Field |
/// | --- | --- |
/// | 0 | [Protocol.fragmentMarker] |
/// | 4 | message id |
/// | 8 | index, from 0 |
/// | 12 | count of fragments |
/// | 16 | data |
class FrameFragmenter {
  /// Throws an [ArgumentError] when [maxFrameSize] is below [minFrameSize].
  FrameFragmenter({
    this.maxFrameSize = Protocol.maxFrameSize,
    int firstMessageId = 0,
  }) : _nextMessageId = firstMessageId {
    checkMaxFrameSize(maxFrameSize);
  }

  /// The smallest [maxFrameSize] accepted.
  static const int minFrameSize = 1024;

  /// The bytes before the data of a fragment.
  static const int headerSize = 16;

  /// Throws an [ArgumentError] when [maxFrameSize] is below [minFrameSize].
  static void checkMaxFrameSize(int maxFrameSize) {
    if (maxFrameSize < minFrameSize) {
      throw ArgumentError.value(
        maxFrameSize,
        'maxFrameSize',
        '[FrameFragmenter] must be at least $minFrameSize bytes',
      );
    }
  }

  /// Whether [data] starts with [Protocol.fragmentMarker].
  static bool isFragment(List<int> data) {
    const marker = Protocol.fragmentMarker;
    if (data.length < marker.length) {
      return false;
    }
    for (var i = 0; i < marker.length; i++) {
      if (data[i] != marker[i]) {
        return false;
      }
    }
    return true;
  }

  /// The largest fragment, header included.
  final int maxFrameSize;

  int _nextMessageId;

  /// Whether [frame] is too large to go whole, or reads as a fragment.
  bool mustSplit(List<int> frame) =>
      frame.length > maxFrameSize || isFragment(frame);

  /// The fragments of [frame], built one at a time, under a new message id.
  Iterable<List<int>> split(List<int> frame) {
    final messageId = _nextMessageId;
    _nextMessageId = messageId == _maxUint32 ? 0 : messageId + 1;

    final chunkSize = maxFrameSize - headerSize;
    final count = max(1, (frame.length + chunkSize - 1) ~/ chunkSize);
    return Iterable.generate(count, (index) {
      final start = index * chunkSize;
      final end = min(start + chunkSize, frame.length);
      final fragment = Uint8List(headerSize + end - start);
      ByteData.sublistView(fragment)
        ..setUint32(_messageIdOffset, messageId)
        ..setUint32(_indexOffset, index)
        ..setUint32(_countOffset, count);
      return fragment
        ..setAll(0, Protocol.fragmentMarker)
        ..setRange(headerSize, fragment.length, frame, start);
    });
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

/// Joins the fragments of [FrameFragmenter] back into whole frames.
class FrameReassembler {
  /// Holds at most [maxMessageSize] bytes of unfinished messages.
  FrameReassembler({this.maxMessageSize = Protocol.maxMessageSize})
      : _pending = {},
        _dropped = LinkedHashSet<int>();

  /// The most unfinished messages held at once.
  static const int maxPendingMessages = 32;

  /// The most bytes held for unfinished messages, all together.
  final int maxMessageSize;

  final Map<int, _PendingFrame> _pending;

  // Ids of dropped messages whose last fragment has not arrived yet.
  final LinkedHashSet<int> _dropped;
  int _pendingBytes = 0;

  /// The bytes held for unfinished messages.
  int get pendingBytes => _pendingBytes;

  /// The number of unfinished messages.
  int get pendingMessages => _pending.length;

  /// Adds [fragment], data for which [FrameFragmenter.isFragment] is true.
  ///
  /// Returns the whole frame once its last fragment arrives, `null` before.
  /// Throws a [FragmentReassemblyException], and drops the message, for a
  /// fragment out of order, a malformed one, a message that grows past
  /// [maxMessageSize], or one more than [maxPendingMessages]. The later
  /// fragments of a dropped message return `null`. The exception of data
  /// shorter than a header has the message id -1.
  List<int>? add(List<int> fragment) {
    if (fragment.length < FrameFragmenter.headerSize) {
      throw FragmentReassemblyException(
        -1,
        '[FrameReassembler] malformed fragment of ${fragment.length} bytes',
      );
    }

    final header = ByteData.sublistView(
      Uint8List.fromList(fragment.sublist(0, FrameFragmenter.headerSize)),
    );
    final id = header.getUint32(_messageIdOffset);
    final index = header.getUint32(_indexOffset);
    final count = header.getUint32(_countOffset);
    final pending = _pending[id];

    if (index >= count) {
      _fail(id, 'malformed fragment $index of $count, message $id');
    }

    final isLast = index == count - 1;
    if (index > 0 && pending == null && _dropped.contains(id)) {
      if (isLast) {
        _dropped.remove(id);
      }
      return null;
    }
    _dropped.remove(id);

    if (index == 0) {
      if (pending != null) {
        _fail(id, 'message $id restarted before its last fragment');
      }
      if (_pending.length >= maxPendingMessages) {
        _fail(id, 'more than $maxPendingMessages messages in reassembly');
      }
    } else if (pending == null ||
        pending.count != count ||
        pending.nextIndex != index) {
      _fail(id, 'fragment $index of $count out of order, message $id');
    }

    final size = fragment.length - FrameFragmenter.headerSize;
    if (_pendingBytes + size > maxMessageSize) {
      _fail(
        id,
        'message $id is larger than $maxMessageSize bytes',
        tooLarge: true,
      );
    }

    final frame = pending ?? _PendingFrame(count);
    _pending[id] = frame;
    frame.add(fragment.sublist(FrameFragmenter.headerSize));
    _pendingBytes += size;

    if (!isLast) {
      return null;
    }

    _drop(id);
    return frame.bytes.takeBytes();
  }

  Never _fail(int messageId, String reason, {bool tooLarge = false}) {
    _drop(messageId);
    if (_dropped.length >= maxPendingMessages) {
      _dropped.remove(_dropped.first);
    }
    _dropped.add(messageId);
    throw FragmentReassemblyException(
      messageId,
      '[FrameReassembler] $reason',
      tooLarge: tooLarge,
    );
  }

  void _drop(int messageId) {
    final frame = _pending.remove(messageId);
    if (frame != null) {
      _pendingBytes -= frame.bytes.length;
    }
  }
}

class _PendingFrame {
  _PendingFrame(this.count) : bytes = BytesBuilder(copy: false);

  final int count;
  final BytesBuilder bytes;
  int nextIndex = 0;

  void add(List<int> data) {
    bytes.add(data);
    nextIndex++;
  }
}
