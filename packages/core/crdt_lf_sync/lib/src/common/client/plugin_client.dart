// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/client/sync_client.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/plugin/client.dart';

abstract interface class PluginClient implements CRDTSyncClient {
  String? get sessionId;

  Future<void> sendMessage(Message message);
}

/// A provider that can provide the client instance.
mixin SocketClientProvider {
  late final PluginClient _client;

  /// The client instance.
  ///
  /// This is set by the client when the plugin is initialized.
  ///
  /// Do not use this property before the plugin is attached to the client.
  PluginClient get client => _client;
}

void attachPlugins(PluginClient client, Iterable<ClientSyncPlugin> plugins) {
  for (final plugin in plugins) {
    plugin._client = client;
  }
}
