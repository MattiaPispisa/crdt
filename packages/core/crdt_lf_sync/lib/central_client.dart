// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Client side of the server–client mode, with `TransportCentralClient`.
///
/// The code calls this mode `Central`: the server holds the document and
/// merges it.
library;

export 'src/central/client/central_sync_manager.dart';
export 'src/central/client/transport_central_client.dart';
export 'src/central/common/common.dart';
export 'src/common/client/incompatibility.dart';
export 'src/common/client/session_client.dart';
export 'src/common/client/status.dart';
export 'src/common/client/sync_client.dart';
export 'src/common/client/sync_fault.dart';
export 'src/common/common/common.dart';
export 'src/plugins/client.dart';
