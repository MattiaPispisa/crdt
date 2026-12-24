// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/client.dart';
import 'package:test/test.dart';

import '../../utils/mock_socket_client.dart';

/// Overrides only the members that existed before the peer-to-peer mode.
class _LegacyPlugin extends ClientSyncPlugin {
  @override
  String get name => 'legacy';

  @override
  MessageCodec<Message> get messageCodec => JsonMessageCodec<Message>(
        toJson: (message) => message.toJson(),
        fromJson: Message.fromJson,
      );

  @override
  void onMessage(Message message) {}

  @override
  void onConnected() {}

  @override
  void onDisconnected() {}

  @override
  void dispose() {}
}

void main() {
  group('ClientSyncPlugin', () {
    test('a plugin with no peer callbacks still compiles and attaches', () {
      final document = CRDTDocument(peerId: PeerId.generate());
      final plugin = _LegacyPlugin();
      final client = MockCRDTSocketClient(
        document: document,
        author: document.peerId,
        plugins: [plugin],
      );

      expect(plugin.client, isA<PluginClient>());
      expect(plugin.client, same(client));
      expect(
        () => plugin
          ..onPeerConnected(document.peerId)
          ..onPeerDisconnected(document.peerId),
        returnsNormally,
      );

      client.dispose();
      document.dispose();
    });
  });
}
