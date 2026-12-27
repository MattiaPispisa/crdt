// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Relay client library for CRDT Socket Sync.
///
/// A relay client syncs a document through a relay server that never
/// interprets CRDT data (see `relay_server.dart`): the relay persists and
/// rebroadcasts opaque change blobs, and merging happens entirely on the
/// clients.
library;

export 'package:crdt_lf_sync/relay_client.dart';

// The old names stay exported for the users of this library.
// ignore: deprecated_member_use_from_same_package
export 'src/deprecated_names.dart' show RelaySocketClient;
