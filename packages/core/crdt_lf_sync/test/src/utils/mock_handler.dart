// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';

import 'mock_operation.dart';

/// Test handler for testing purposes
final class MockHandler extends Handler<String> {
  MockHandler(super.doc) : super(spec: spec);

  static final HandlerSpec<MockHandler> spec = HandlerSpec(
    'MockHandler',
    (doc, id) => MockHandler(doc),
    formats: const HandlerFormats(
      operationKinds: {OperationType.kindInsert},
      blobVersions: BlobVersionRange.single(1),
    ),
  );

  @override
  String get id => 'test-handler';

  @override
  Uint8List getSnapshotState() => Uint8List.fromList(utf8.encode('test_state'));

  @override
  late final OperationDecoders operationDecoders = {
    OperationType.kindInsert: (body) => MockOperation(this),
  };
}
