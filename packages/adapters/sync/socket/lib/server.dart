// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// The aliases are exported from this package.
// ignore_for_file: deprecated_member_use_from_same_package

/// Central server library for CRDT Socket Sync.
library;

export 'package:crdt_lf_sync/central_server.dart';

export 'src/common/common/web_socket_channel_connection.dart';
// The old names stay exported for the users of this library.
export 'src/deprecated_names.dart'
    show
        CRDTSocketServer,
        DocumentClientSession,
        DocumentSessionHost,
        SessionEventChangeApplied,
        SocketServerProvider,
        SyncMessage,
        SyncSessionEvent,
        SyncSessionEventGeneric,
        SyncSessionEventType;
