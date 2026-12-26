// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/codec.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/common/message.dart';

/// Reads the data one side put on the wire, in order.
extension Wire on List<List<int>> {
  /// The binary fragments.
  Iterable<List<int>> get fragments => where(FrameFragmenter.isFragment);

  /// The messages sent whole.
  Iterable<Message> messages(MessageCodec<Message> codec) =>
      where((data) => !FrameFragmenter.isFragment(data))
          .map(codec.decode)
          .nonNulls;

  /// What went from the first fragment to the last one.
  List<List<int>> get duringFragments =>
      sublist(indexOf(fragments.first), indexOf(fragments.last));
}
