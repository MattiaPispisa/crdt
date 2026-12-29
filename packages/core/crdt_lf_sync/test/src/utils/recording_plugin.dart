// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/peer.dart';

/// A plugin that logs each call; it reads and writes the awareness messages.
class RecordingPlugin extends ClientSyncPlugin {
  final List<String> events = [];
  final List<Message> received = [];

  /// Runs at each message received.
  void Function()? onReceived;

  /// Runs as the client connects.
  void Function()? onConnect;

  /// When set, every connection callback throws it.
  Error? error;

  void _log(String event) {
    events.add(event);
    final error = this.error;
    if (error != null) {
      throw error;
    }
  }

  @override
  String get name => 'recording';

  @override
  MessageCodec<Message> get messageCodec => const JsonMessageCodec<Message>(
        toJson: _toJson,
        fromJson: AwarenessMessage.fromJson,
      );

  static Map<String, dynamic>? _toJson(Message message) =>
      message is AwarenessMessage ? message.toJson() : null;

  @override
  void onMessage(Message message) {
    events.add('message');
    received.add(message);
    onReceived?.call();
  }

  @override
  void onConnected() {
    onConnect?.call();
    _log('connected');
  }

  @override
  void onDisconnected() => _log('disconnected');

  @override
  void dispose() => events.add('dispose');
}

/// A [RecordingPlugin] that also logs the links.
class LinkRecordingPlugin extends RecordingPlugin implements PeerLinkObserver {
  /// Runs as a link opens.
  void Function()? onLinkOpen;

  /// Runs as a peer is told gone.
  void Function()? onLinkGone;

  @override
  void onPeerConnected(PeerId peer) {
    onLinkOpen?.call();
    _log('+${_short(peer)}');
  }

  @override
  void onPeerDisconnected(PeerId peer) {
    onLinkGone?.call();
    _log('-${_short(peer)}');
  }

  static int _short(PeerId peer) => int.parse(peer.toString().split('-').last);
}
