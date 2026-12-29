// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Server–client mode of `crdt_socket_sync` on a Dart Frog backend.
///
/// The HTTP server stays Dart Frog's; each upgraded socket is handed to a
/// [CentralSessionHost], which holds the documents. It takes aligned snapshots
/// only with `alignedCompactAfter`.
library;

import 'package:crdt_socket_sync/server.dart';

export 'package:crdt_socket_sync/server.dart'
    show
        CRDTServerRegistry,
        CentralServerEventTypeChecks,
        CentralSessionHost,
        // The old name stays exported for the users of this library.
        // ignore: deprecated_member_use
        DocumentSessionHost,
        SessionHostServer,
        SessionHostState,
        WebSocketChannelConnection;

export 'src/sync/handler.dart';
export 'src/sync/provider.dart';
