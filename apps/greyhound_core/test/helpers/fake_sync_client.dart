// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/relay_client.dart';

/// Minimal in-memory [RelaySocketClient] to drive the awareness plugin
/// without a real transport. Extends the abstract class so the plugin
/// back-reference is wired in the constructor.
class FakeSyncClient extends RelaySocketClient {
  FakeSyncClient({
    required this.document,
    super.plugins,
    this.sessionId = 'me',
  });

  @override
  final CRDTDocument document;

  final List<Message> sent = [];

  @override
  PeerId get author => document.peerId;

  /// `null` stands for a client that never connected.
  @override
  final String? sessionId;

  @override
  int get pendingChangesCount => 0;

  @override
  int get lastKnownSeq => 0;

  @override
  ConnectionStatus get connectionStatusValue => ConnectionStatus.connected;

  @override
  Stream<ConnectionStatus> get connectionStatus => const Stream.empty();

  @override
  Stream<Message> get messages => const Stream.empty();

  @override
  Future<bool> connect() async => true;

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> sendMessage(Message message) async => sent.add(message);

  @override
  Future<void> sendChange(Change change) async {}

  @override
  Future<void> requestSync() async {}

  @override
  void dispose() {}
}
