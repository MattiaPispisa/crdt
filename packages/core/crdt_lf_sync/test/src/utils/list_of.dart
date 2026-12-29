// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';

/// The list the server tests write into.
CRDTListHandler<String> listOf(CRDTDocument document) =>
    CRDTListHandler<String>(
      document,
      'list',
      handlerType: 'CRDTListHandler<String>',
    );
