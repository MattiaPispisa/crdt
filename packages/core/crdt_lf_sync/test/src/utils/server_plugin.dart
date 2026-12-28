// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/session_host.dart';

import 'original_fault.dart';

/// Logs each hook, and raises [fault] in the hook named [failsIn].
class TestServerPlugin extends ServerSyncPlugin {
  TestServerPlugin(this.name, {this.failsIn, this.fault}) : calls = [];

  @override
  final String name;

  final String? failsIn;
  final OriginalFault? fault;
  final List<String> calls;

  void _log(String hook) {
    calls.add(hook);
    if (hook == failsIn) {
      fault!.raise();
    }
  }

  @override
  MessageCodec<Message> get messageCodec => const _NoMessages();

  @override
  void onNewSession(ClientSession session) => _log('onNewSession');

  @override
  void onMessage(ClientSession session, Message message) => _log('onMessage');

  @override
  void onDocumentRegistered(ClientSession session, String documentId) =>
      _log('onDocumentRegistered');

  @override
  void onSessionClosed(ClientSession session) => _log('onSessionClosed');

  @override
  void dispose() => _log('dispose');
}

class _NoMessages implements MessageCodec<Message> {
  const _NoMessages();

  @override
  List<int>? encode(Message message) => null;

  @override
  Message? decode(List<int> data) => null;
}
