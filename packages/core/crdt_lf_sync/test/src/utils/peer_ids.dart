// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';

/// A fixed peer id that ends with [n]; a greater [n] sorts later.
PeerId testPeerId(int n) =>
    PeerId.parse('00000000-0000-4000-8000-${'$n'.padLeft(12, '0')}');
