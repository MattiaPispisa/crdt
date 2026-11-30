// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:math';

import 'package:crdt_lf/crdt_lf.dart';
import '../common/handler_benchmark.dart';

class PNCounterHandlerBenchmark
    extends BaseHandlerOperationsBenchmark<CRDTPNCounterHandler> {
  PNCounterHandlerBenchmark({required super.useIncrementalCacheUpdate})
      : super(
          handlerName: 'CRDTPNCounterHandler',
          handlerFactory: (document) => CRDTPNCounterHandler(
            document,
            'counter',
            handlerType: 'CRDTPNCounterHandler',
            scale: 2,
          ),
        );

  @override
  PNCounterValue getHandlerValue(CRDTPNCounterHandler handler) {
    return handler.value;
  }

  @override
  List<HandlerOperation<CRDTPNCounterHandler>> generateOperations(
    int count,
  ) {
    final random = Random(42); // Fixed seed for reproducible results
    return [
      for (var i = 0; i < count; i++)
        if (random.nextBool())
          _increment(random.nextInt(1000) + 1)
        else
          _decrement(random.nextInt(1000) + 1),
    ];
  }
}

HandlerOperation<CRDTPNCounterHandler> _increment(int units) =>
    (handler) => handler.increment(units);

HandlerOperation<CRDTPNCounterHandler> _decrement(int units) =>
    (handler) => handler.decrement(units);

void main() {
  PNCounterHandlerBenchmark(useIncrementalCacheUpdate: true).report();
}
