// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/central_client.dart';
import 'package:test/test.dart';

/// Matches a [ClientAwareness] with the same JSON as [expected].
Matcher isClientAwareness(ClientAwareness expected) => isA<ClientAwareness>()
    .having((state) => state.toJson(), 'toJson()', expected.toJson());

/// Matches a [DocumentAwareness] with the same JSON as [expected].
Matcher isDocumentAwareness(DocumentAwareness expected) =>
    isA<DocumentAwareness>()
        .having((state) => state.toJson(), 'toJson()', expected.toJson());
