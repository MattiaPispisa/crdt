// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/peer.dart';
import 'package:test/test.dart';

/// Prints each of [faults], as faults of [name], if the test fails.
void printFaultsOnFailure(String name, Stream<SyncFault> faults) =>
    faults.listen(
      (fault) => printOnFailure('$name: $fault\n${fault.stackTrace ?? ''}'),
    );
