// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/plugin/common.dart';

/// {@template plugin_aware_message_codec}
/// The codec of the protocol plus one per plugin, picked by message type.
///
/// A message in the plugin range (from [MessageTypeValue.firstPluginValue])
/// belongs to a plugin; anything below it belongs to the protocol. [encode]
/// routes on that, so a plugin's codec is the one that writes its own
/// messages. [decode] has bytes rather than a message, so it asks each codec
/// in turn and takes the first that reads them — a codec answers `null` for a
/// frame that is not its own.
///
/// `null` means no codec here handles that message, as with a plugin this
/// build does not have. When no codec reads a frame and one of them threw,
/// [decode] throws that error.
/// {@endtemplate}
class PluginAwareMessageCodec implements MessageCodec<Message> {
  /// {@macro plugin_aware_message_codec}
  ///
  /// [defaultCodec] reads and writes the protocol's own messages.
  /// [pluginCodecs] are consulted for the plugin range, in order.
  const PluginAwareMessageCodec({
    required MessageCodec<Message> defaultCodec,
    List<MessageCodec<Message>> pluginCodecs = const [],
  })  : _defaultCodec = defaultCodec,
        _pluginCodecs = pluginCodecs;

  /// {@macro plugin_aware_message_codec}
  ///
  /// Takes the codec of every plugin in [plugins].
  factory PluginAwareMessageCodec.fromPlugins({
    required MessageCodec<Message> defaultCodec,
    required List<SyncPlugin> plugins,
  }) {
    return PluginAwareMessageCodec(
      defaultCodec: defaultCodec,
      pluginCodecs: plugins.map((e) => e.messageCodec).toList(),
    );
  }

  /// The codec for the protocol's own messages.
  final MessageCodec<Message> _defaultCodec;

  /// The codecs of the plugins, for the plugin range.
  final List<MessageCodec<Message>> _pluginCodecs;

  @override
  Message? decode(List<int> data) {
    (Object, StackTrace)? failure;

    for (final codec in [_defaultCodec, ..._pluginCodecs]) {
      try {
        final message = codec.decode(data);
        if (message != null) {
          return message;
        }
      } catch (error, stackTrace) {
        // A codec may throw on a frame that is not its own: the next ones may
        // still read it.
        failure ??= (error, stackTrace);
      }
    }

    if (failure case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
    return null;
  }

  @override
  List<int>? encode(Message message) {
    if (message.type.value < MessageTypeValue.firstPluginValue) {
      return _defaultCodec.encode(message);
    }

    for (final codec in _pluginCodecs) {
      final data = codec.encode(message);
      if (data != null) {
        return data;
      }
    }

    return null;
  }
}
