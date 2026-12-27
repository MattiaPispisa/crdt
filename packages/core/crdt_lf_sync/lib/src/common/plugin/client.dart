// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/client/plugin_client.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/plugin/plugin.dart';

/// Base class for all client plugins.
///
/// `extends` (not ~~implements~~) this class to make the plugin work.
///
/// Once the plugin is attached to the client the [PluginClient]
/// will be available.
///
/// What a hook throws synchronously becomes a fault of the client, of kind
/// `plugin`.
abstract class ClientSyncPlugin
    with PluginClientProvider
    implements SyncPlugin {
  /// Called when a message is received.
  ///
  /// The plugin can then react to the message, for example by sending a
  /// response.
  void onMessage(Message message);

  /// Called when the client is disconnected.
  void onDisconnected();

  /// Called when the client is connected.
  void onConnected();
}
