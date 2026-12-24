// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/fragment.dart'
    show FragmentReassemblyException;
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/common/liveness.dart';
import 'package:crdt_lf_sync/src/common/common/outbound_queue.dart';
import 'package:crdt_lf_sync/src/common/common/protocol.dart';

/// Sends and receives frames of any size over one connection.
class FrameChannel {
  /// Throws an [ArgumentError] when [maxFrameSize] is below
  /// [FrameFragmenter.minFrameSize].
  ///
  /// With [extendsTimeoutOnUpload], a frame over [maxFrameSize] delays
  /// [isExpired] by the time its upload takes.
  FrameChannel({
    required Future<void> Function(List<int> data) onSend,
    required Duration timeout,
    int maxBufferSize = Protocol.maxBufferSize,
    int maxFrameSize = Protocol.maxFrameSize,
    int maxMessageSize = Protocol.maxMessageSize,
    this.peerJoinsFragments = false,
    bool extendsTimeoutOnUpload = false,
  })  : _queue = OutboundQueue(onSend: onSend, maxBufferSize: maxBufferSize),
        _fragmenter = FrameFragmenter(maxFrameSize: maxFrameSize),
        _reassembler = FrameReassembler(maxMessageSize: maxMessageSize),
        _liveness = Liveness(timeout: timeout),
        _extendsTimeoutOnUpload = extendsTimeoutOnUpload;

  final OutboundQueue _queue;
  final FrameFragmenter _fragmenter;
  final FrameReassembler _reassembler;
  final Liveness _liveness;
  final bool _extendsTimeoutOnUpload;

  /// Whether the other side joins fragments; `false` sends whole frames.
  bool peerJoinsFragments;

  /// The most bytes held for incomplete frames, all together.
  int get maxMessageSize => _reassembler.maxMessageSize;

  /// The time of the last sign of life.
  DateTime get lastActivity => _liveness.lastActivity;

  /// Whether the other side has been silent for too long.
  bool get isExpired => _liveness.isExpired;

  /// Records a sign of life.
  void touch() => _liveness.touch();

  /// Queues a whole [frame] of any size.
  ///
  /// An [urgent] frame goes ahead of what waits, also between two fragments,
  /// unless it takes more than one fragment itself. Throws like
  /// [OutboundQueue.add].
  Future<void> send(List<int> frame, {bool urgent = false}) {
    if (_extendsTimeoutOnUpload && frame.length > _fragmenter.maxFrameSize) {
      _liveness.noteUpload(frame.length);
    }

    if (!peerJoinsFragments || !_fragmenter.mustSplit(frame)) {
      return _queue.add(frame, urgent: urgent);
    }

    final fragments = _fragmenter.split(frame);
    return fragments.length == 1
        ? _queue.add(fragments.single, urgent: urgent)
        : _queue.addAll(fragments, size: frame.length);
  }

  /// Reads incoming [data] and records the activity.
  ///
  /// Returns the whole frame, or `null` while a fragmented one is incomplete.
  /// Throws a [FragmentReassemblyException] when it drops a fragmented frame.
  List<int>? receive(List<int> data) {
    _liveness.touch();
    return FrameFragmenter.isFragment(data) ? _reassembler.add(data) : data;
  }

  /// Drops what waits to be sent. A later [send] throws a [StateError].
  void close() => _queue.close();
}
