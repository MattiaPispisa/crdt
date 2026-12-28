// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/client/client_strings.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/plugin/client.dart';

/// Runs [notify] on [plugin]; what it throws goes to [reportFault].
void guardPlugin(
  ClientSyncPlugin plugin,
  void Function(ClientSyncPlugin plugin) notify, {
  required void Function(SyncFault fault) reportFault,
}) {
  try {
    notify(plugin);
  } catch (error, stackTrace) {
    reportFault(
      SyncFault(
        reason: ClientStrings.notifyPlugin(plugin.name),
        error: error,
        stackTrace: stackTrace,
        kind: SyncFaultKind.plugin,
      ),
    );
  }
}
