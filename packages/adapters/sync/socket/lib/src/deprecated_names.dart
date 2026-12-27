// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/client.dart';
import 'package:crdt_lf_sync/relay_client.dart';
import 'package:crdt_lf_sync/server.dart';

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
