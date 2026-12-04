// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Relay client library for CRDT Socket Sync.
///
/// A relay client syncs a document through a relay server that never
/// interprets CRDT data (see `relay_server.dart`): the relay persists and
/// rebroadcasts opaque change blobs, and merging happens entirely on the
/// clients.
library;

export 'src/common/client/incompatibility.dart';
export 'src/common/client/status.dart';
export 'src/common/client/sync_fault.dart';
export 'src/common/common/common.dart';
export 'src/plugins/client.dart';
export 'src/relay/client/relay_client.dart';
export 'src/relay/client/relay_sync_manager.dart';
export 'src/relay/client/transport_relay_client.dart';
export 'src/relay/common/common.dart';
