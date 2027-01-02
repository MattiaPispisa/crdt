// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

// The aliases are exported from this package.
// ignore_for_file: deprecated_member_use_from_same_package

/// Central client library for CRDT Socket Sync.
library;

export 'package:crdt_lf_sync/central_client.dart';

// The old names stay exported for the users of this library.
export 'src/deprecated_names.dart'
    show
        CRDTSocketClient,
        SessionEventChangeApplied,
        SocketClientProvider,
        SyncManager,
        SyncMessage,
        SyncSessionEvent,
        SyncSessionEventGeneric,
        SyncSessionEventType;
