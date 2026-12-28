// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// ignore_for_file: avoid_setters_without_getters just for testing

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/central_client.dart';

/// Mock implementation of CRDTSessionClient for testing
class MockCRDTSessionClient extends CRDTSessionClient {
  MockCRDTSessionClient({
    required this.document,
    required this.author,
    super.plugins,
  });

  @override
  final CRDTDocument document;

  @override
  String? get sessionId => 'test-session-id';

  @override
  final PeerId author;

  final List<Message> _sentMessages = [];

  List<Message> get sentMessages => List.from(_sentMessages);

  final StreamController<Message> _messagesController =
      StreamController<Message>.broadcast();

  /// How many sends were asked, the failed ones included.
  int sendAttempts = 0;

  bool _isConnected = false;
  bool _shouldThrowOnSendMessage = false;

  @override
  Stream<Message> get messages => _messagesController.stream;

  @override
  Future<bool> connect() async {
    _isConnected = true;
    updateConnectionStatus(ConnectionStatus.connected);
    return true;
  }

  @override
  Future<void> disconnect() async {
    _isConnected = false;
    updateConnectionStatus(ConnectionStatus.disconnected);
  }

  @override
  Future<void> sendMessage(Message message) async {
    sendAttempts++;
    if (_shouldThrowOnSendMessage) {
      throw Exception('Mock error when sending message');
    }
    _sentMessages.add(message);
  }

  @override
  Future<void> sendChange(Change change) async {
    final message = CentralMessage.change(
      documentId: document.peerId.toString(),
      change: change,
    );
    await sendMessage(message);
  }

  @override
  Future<void> requestSync() async {
    final message = CentralMessage.documentStatusRequest(
      documentId: document.documentId,
      versionVector: document.getVersionVector(),
    );
    await sendMessage(message);
  }

  @override
  void dispose() {
    closeClientStreams();
    unawaited(_messagesController.close());
  }

  // The protected surface, reachable from a test.
  //
  // A subclass may use its own protected members; a test may not. These forward
  // so the refusal paths can be driven without silencing the lint at every call
  // site.

  void refuse({required String code, required String reason}) =>
      refuseBuild(code: code, reason: reason);

  bool refuseProtocolMismatch(int serverVersion) =>
      refuseServerProtocolMismatch(serverVersion);

  void receiveError(ErrorMessage message) => handleErrorMessage(message);

  Future<bool> performHandshake() => handshake.perform(
        send: () async {},
        timeout: Protocol.handshakeTimeout,
      );

  // Test helper methods
  set setShouldThrowOnSendMessage(bool shouldThrow) {
    _shouldThrowOnSendMessage = shouldThrow;
  }

  void clearSentMessages() {
    _sentMessages.clear();
  }

  Message? getLastSentMessage() {
    return _sentMessages.isEmpty ? null : _sentMessages.last;
  }

  List<Message> getSentMessagesOfType<T extends Message>() {
    return _sentMessages.whereType<T>().toList();
  }

  bool get isConnected => _isConnected;

  void setConnectionStatus(ConnectionStatus status) =>
      updateConnectionStatus(status);
}
