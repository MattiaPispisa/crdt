// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Relay server library for CRDT Socket Sync.
///
/// A relay server rebroadcasts opaque CRDT change blobs to the other clients
/// of a room and persists them in a `RelayStore`, without ever interpreting
/// CRDT data: merging is entirely a client concern.
library;

export 'package:crdt_lf_sync/relay_server.dart';

export 'src/common/common/web_socket_channel_connection.dart';
