// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';

import 'original_fault.dart';

/// A document that raises [fault] on every incoming change.
class FailingDocument extends CRDTDocument {
  FailingDocument(this.fault);

  final OriginalFault fault;

  @override
  bool applyChange(Change change, {Object? origin}) => fault.raise();

  @override
  int importChanges(List<Change> changes, {Object? origin}) => fault.raise();
}
