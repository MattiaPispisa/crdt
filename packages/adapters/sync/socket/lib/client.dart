// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Client library for CRDT Socket Sync
library;

export 'package:crdt_lf_sync/client.dart';

// The old names stay exported for the users of this library.
// ignore: deprecated_member_use_from_same_package
export 'src/deprecated_names.dart' show CRDTSocketClient, SocketClientProvider;
