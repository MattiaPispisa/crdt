// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Server–client mode of `crdt_lf_sync` on a Serverpod web server.
///
/// The HTTP server stays Serverpod's; each upgraded socket is handed to a
/// [CentralSessionHost], which holds the documents. It takes aligned snapshots
/// only with `alignedCompactAfter`.
library;

import 'package:crdt_lf_sync/central_server.dart';

export 'package:crdt_lf_sync/central_server.dart'
    show
        CRDTServerRegistry,
        CentralServerEventTypeChecks,
        CentralSessionHost,
        SessionHostServer,
        SessionHostState;

export 'src/common/relic_web_socket_connection.dart';
export 'src/sync/route.dart';
