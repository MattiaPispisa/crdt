// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf/src/change/change_log.dart';
import 'package:hlc_dart/hlc_dart.dart';
import 'package:test/test.dart';

import '../helpers/handler.dart';

void main() {
  group('ChangeLog', () {
    group('sortTopologically', () {
      final authors = [PeerId.generate(), PeerId.generate()]..sort();
      final operation = TestOperation.fromHandler(TestHandler(CRDTDocument()));

      Change change(
        int counter, [
        Set<Change> deps = const {},
        int author = 0,
      ]) =>
          Change(
            id: OperationId(
              authors[author],
              HybridLogicalClock(l: 1, c: counter),
            ),
            operation: operation,
            deps: {for (final dep in deps) dep.id},
            author: authors[author],
          );

      void expectOrder(List<Change> expected) {
        final input = [...expected];
        for (var i = 0; i < input.length; i++) {
          input.add(input.removeAt(0));
          expect(ChangeLog.sortTopologically(input), expected);
          expect(
            ChangeLog.sortTopologically(input.reversed.toList()),
            expected,
          );
        }
      }

      test('puts dependencies first', () {
        final first = change(1);
        final second = change(2, {first});

        expectOrder([
          first,
          second,
          change(3, {second}),
        ]);
      });

      test('puts the lowest clock first, then the lowest author', () {
        final first = change(1);
        final second = change(2, {first});

        expectOrder([
          first,
          second,
          change(3),
          change(3, {second}, 1),
          change(4),
        ]);
      });

      test('puts a change after a dependency with a higher clock', () {
        final late = change(5, {}, 1);
        final early = change(2, {late});

        expectOrder([
          change(1),
          change(4),
          late,
          early,
          change(3, {early}),
          change(6),
        ]);
      });
    });
  });
}
