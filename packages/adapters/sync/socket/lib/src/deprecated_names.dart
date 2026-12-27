// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/central_client.dart';
import 'package:crdt_lf_sync/central_server.dart';
import 'package:crdt_lf_sync/relay_client.dart';

/// The old name of [CRDTSessionClient].
@Deprecated('Use CRDTSessionClient instead.')
typedef CRDTSocketClient = CRDTSessionClient;

/// The old name of [CRDTSyncServer].
@Deprecated('Use CRDTSyncServer instead.')
typedef CRDTSocketServer = CRDTSyncServer;

/// The old name of [RelayClient].
@Deprecated('Use RelayClient instead.')
typedef RelaySocketClient = RelayClient;

/// The old name of [PluginClientProvider].
@Deprecated('Use PluginClientProvider instead.')
typedef SocketClientProvider = PluginClientProvider;

/// The old name of [PluginServerProvider].
@Deprecated('Use PluginServerProvider instead.')
typedef SocketServerProvider = PluginServerProvider;

/// The old name of [CentralSyncManager].
@Deprecated('Use CentralSyncManager instead.')
typedef SyncManager = CentralSyncManager;

/// The old name of [CentralMessage].
@Deprecated('Use CentralMessage instead.')
typedef SyncMessage = CentralMessage;

/// The old name of [CentralSessionEvent].
@Deprecated('Use CentralSessionEvent instead.')
typedef SyncSessionEvent = CentralSessionEvent;

/// The old name of [CentralSessionEventGeneric].
@Deprecated('Use CentralSessionEventGeneric instead.')
typedef SyncSessionEventGeneric = CentralSessionEventGeneric;

/// The old name of [CentralSessionEventType].
@Deprecated('Use CentralSessionEventType instead.')
typedef SyncSessionEventType = CentralSessionEventType;

/// The old name of [CentralSessionEventChangeApplied].
@Deprecated('Use CentralSessionEventChangeApplied instead.')
typedef SessionEventChangeApplied = CentralSessionEventChangeApplied;

/// The old name of [CentralSessionHost].
@Deprecated('Use CentralSessionHost instead.')
typedef DocumentSessionHost = CentralSessionHost;

/// The old name of [CentralClientSession].
@Deprecated('Use CentralClientSession instead.')
typedef DocumentClientSession = CentralClientSession;
