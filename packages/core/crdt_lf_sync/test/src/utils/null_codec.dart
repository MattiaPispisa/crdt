// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/codec.dart';
import 'package:crdt_lf_sync/src/common/common/message.dart';

/// A codec that never encodes nor decodes anything.
class NullCodec implements MessageCodec<Message> {
  const NullCodec();

  @override
  List<int>? encode(Message message) => null;

  @override
  Message? decode(List<int> data) => null;
}
