// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/plugin_client.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/plugin/plugin.dart';

/// Base class for all client plugins.
///
/// `extends` (not ~~implements~~) this class to make the plugin work.
///
/// Once the plugin is attached to the client the [PluginClient]
/// will be available.
abstract class ClientSyncPlugin
    with SocketClientProvider
    implements SyncPlugin {
  /// Called when a message is received.
  ///
  /// With a server, every message of the server arrives here. In peer-to-peer
  /// mode only plugin messages arrive (type code 100 and up), and the call
  /// does not say which peer sent them.
  void onMessage(Message message);

  /// Called when the client is disconnected.
  ///
  /// In peer-to-peer mode: from the signaling room.
  void onDisconnected();

  /// Called when the client is connected.
  ///
  /// In peer-to-peer mode: to the signaling room.
  void onConnected();

  /// Called in peer-to-peer mode each time a link with [peer] opens, also
  /// when it replaces another one.
  void onPeerConnected(PeerId peer) {}

  /// Called in peer-to-peer mode when no open link with [peer] remains.
  void onPeerDisconnected(PeerId peer) {}
}
