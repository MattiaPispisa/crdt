// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/incompatibility.dart';
import 'package:crdt_lf_sync/src/common/client/status.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';

/// A client that syncs one [document]: what a replica and a UI need.
abstract interface class CRDTSyncClient {
  /// The document this client syncs.
  CRDTDocument get document;

  /// The current connection status.
  ConnectionStatus get connectionStatusValue;

  /// The moves of [connectionStatusValue].
  Stream<ConnectionStatus> get connectionStatus;

  /// The failures of this client, each one once. See [SyncFault].
  Stream<SyncFault> get faults;

  /// The last fault, or `null` while there has been none.
  SyncFault? get lastFault;

  /// Why the other side refused this build, or `null` while it has not.
  SyncIncompatibility? get incompatibility;

  /// Starts to sync [document]; `true` once connected.
  Future<bool> connect();

  /// Stops syncing [document].
  Future<void> disconnect();

  /// Stops syncing and releases the client for good.
  void dispose();
}
