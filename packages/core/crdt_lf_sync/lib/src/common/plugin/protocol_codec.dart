// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/plugin/common.dart';

/// The JSON codec of the messages [fromJson] reads, and of the shared ones.
MessageCodec<Message> jsonProtocolCodec([
  Message? Function(Map<String, dynamic> json)? fromJson,
]) =>
    JsonMessageCodec<Message>(
      toJson: (message) => message.toJson(),
      fromJson: (json) => fromJson?.call(json) ?? Message.fromJson(json),
    );

/// [codec] with the codecs of [plugins], compressed by [compressor].
CompressedCodec<Message> protocolCodec(
  MessageCodec<Message> codec, {
  List<SyncPlugin> plugins = const [],
  Compressor? compressor,
}) =>
    CompressedCodec<Message>(
      PluginAwareMessageCodec.fromPlugins(
        defaultCodec: codec,
        plugins: plugins,
      ),
      compressor: compressor,
    );
