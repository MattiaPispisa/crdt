// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/common.dart';

/// A message type in the plugin range.
enum _PluginType implements MessageTypeValue {
  greet(MessageTypeValue.firstPluginValue);

  const _PluginType(this.value);

  @override
  final int value;
}

/// A message of a plugin.
class PluginMessage extends Message {
  const PluginMessage({required String documentId})
      : super(_PluginType.greet, documentId);

  @override
  Map<String, dynamic> toJson() => {
        'type': _PluginType.greet.value,
        'documentId': documentId,
      };
}
