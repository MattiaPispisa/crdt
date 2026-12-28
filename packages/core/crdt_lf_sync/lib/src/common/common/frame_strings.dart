// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:meta/meta.dart';

/// The strings of a fragmented message that cannot be joined.
@internal
abstract final class FrameStrings {
  static String shortFragment(int bytes) =>
      '[FrameReassembler] malformed fragment of $bytes bytes';

  static String malformedFragment(int index, int count, int messageId) =>
      '[FrameReassembler] malformed fragment $index of $count, '
      'message $messageId';

  static String restarted(int messageId) =>
      '[FrameReassembler] message $messageId restarted before its last '
      'fragment';

  static String tooManyMessages(int max) =>
      '[FrameReassembler] more than $max messages in reassembly';

  static String outOfOrder(int index, int count, int messageId) =>
      '[FrameReassembler] fragment $index of $count out of order, '
      'message $messageId';

  static String tooLarge(int messageId, int max) =>
      '[FrameReassembler] message $messageId is larger than $max bytes';
}
