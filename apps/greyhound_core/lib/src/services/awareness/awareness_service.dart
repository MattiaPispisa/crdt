// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:ui';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/plugins.dart';
import 'package:en_logger/en_logger.dart';
import 'package:flutter/foundation.dart';

import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/logging/app_logger.dart';
import 'package:greyhound_core/src/services/awareness/peer_state.dart';

export 'package:greyhound_core/src/services/awareness/peer_state.dart';

/// Ephemeral presence, adapting the package's [ClientAwarenessPlugin] to the
/// UI: exposes remote peers as a [ValueNotifier] of [PeerState]s and
/// publishes the local state (name, color, text cursor) as plugin metadata.
///
/// Attach [plugin] to the room's sync client; the client owns the
/// plugin lifecycle (it disposes it).
class AwarenessService {
  AwarenessService({
    required this.name,
    required this.color,
    Duration throttle = const Duration(milliseconds: 75),
  }) : plugin = ClientAwarenessPlugin(
         throttleDuration: throttle,
         initialMetadata: PeerState(name: name, color: color).toJson(),
       ),
       _logger = loggerFor(LogScope.awareness) {
    _subscription = plugin.awarenessStream.listen(_onAwareness);
  }

  final String name;
  final Color color;

  /// The underlying awareness plugin, to be passed to the sync client.
  final ClientAwarenessPlugin plugin;

  /// Remote peers keyed by session id (self excluded).
  final ValueNotifier<Map<String, PeerState>> peers = ValueNotifier(const {});

  final EnLogger _logger;

  StreamSubscription<DocumentAwareness>? _subscription;

  void _onAwareness(DocumentAwareness awareness) {
    final sessionId = plugin.client.sessionId;
    final previous = peers.value;
    final next = peers.value = {
      for (final entry in awareness.states.entries)
        // Skip self and peers that have not published a state yet
        // (a fresh joiner has empty metadata until its first update).
        if (entry.key != sessionId && entry.value.metadata.isNotEmpty)
          entry.key: PeerState.fromJson(entry.value.metadata),
    };
    for (final MapEntry(key: id, value: peer) in next.entries) {
      if (!previous.containsKey(id)) {
        _logger.info('${peer.name} joined ($id)');
      }
    }
    for (final MapEntry(key: id, value: peer) in previous.entries) {
      if (!next.containsKey(id)) {
        _logger.info('${peer.name} left ($id)');
      }
    }
  }

  /// Updates the local text cursor; `null` anchors withdraw it (blur).
  /// Throttled by the plugin.
  void setLocalCursor(FugueElementID? base, FugueElementID? extent) {
    // The plugin merges metadata, so name/color (from initialMetadata) are
    // preserved and `cursor: null` withdraws the cursor.
    plugin.updateLocalState({
      'cursor': base == null
          ? null
          : PeerCursor(base: base, extent: extent).toJson(),
    });
  }

  void dispose() {
    unawaited(_subscription?.cancel());
    _subscription = null;
    peers.dispose();
  }
}
