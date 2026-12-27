// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Server side of the server–client mode, with `CentralSessionHost`.
///
/// The code calls this mode `Central`: the server holds the document and
/// merges it.
library;

export 'src/central/common/common.dart';
export 'src/central/server/central_client_session.dart';
export 'src/central/server/central_session_host.dart';
export 'src/central/server/document_catalog.dart';
export 'src/central/server/in_memory_server_registry.dart';
export 'src/central/server/persistent_server_registry.dart';
export 'src/central/server/registry.dart';
export 'src/central/server/server_event.dart';
export 'src/common/common/common.dart';
export 'src/common/server/client_session.dart';
export 'src/common/server/client_session_event.dart';
export 'src/common/server/event.dart';
export 'src/common/server/session_host.dart';
export 'src/common/server/sync_server.dart';
export 'src/plugins/server.dart';
