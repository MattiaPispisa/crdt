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
// The old names stay exported for the users of this library.
// ignore: deprecated_member_use_from_same_package
export 'src/deprecated_names.dart' show CRDTSocketServer, SocketServerProvider;
