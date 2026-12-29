// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';

/// Waits until the value of [text] is [expected], through the updates of its
/// document.
Future<void> reachesText(CRDTFugueTextHandler text, String expected) => waitFor(
      (text.doc as CRDTDocument).updates,
      () => text.value == expected,
    );
