// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'central_system.dart';
import 'relay_system.dart';
import 'sync_conformance.dart';

/// Every mode the suite runs on.
final syncModes = <String, SyncSystem Function()>{
  'central, in memory': InMemoryCentralSystem.new,
  'central, persistent': PersistentCentralSystem.new,
  'relay': RelaySystem.new,
};

void main() => syncModes.forEach(runSyncConformanceTests);
