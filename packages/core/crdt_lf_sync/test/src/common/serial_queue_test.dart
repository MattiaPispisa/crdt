// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/src/common/common/serial_queue.dart';
import 'package:test/test.dart';

void main() {
  group('SerialQueue', () {
    late SerialQueue queue;
    late List<String> log;

    setUp(() {
      queue = SerialQueue();
      log = [];
    });

    Future<void> Function() job(String name, [Future<void>? until]) =>
        () async {
          log.add('$name starts');
          await until;
          log.add('$name ends');
        };

    test('runs one work at a time, in order of arrival', () async {
      final gate = Completer<void>();

      final first = queue.run(job('first', gate.future));
      final second = queue.run(job('second'));
      await pumpEventQueue();
      expect(log, ['first starts']);

      gate.complete();
      await Future.wait([first, second]);
      expect(
        log,
        ['first starts', 'first ends', 'second starts', 'second ends'],
      );
    });

    test('gives each caller the result of its work', () async {
      final first = queue.run(() => 1);
      final second = queue.run(() => Future.value('two'));

      expect(await first, 1);
      expect(await second, 'two');
    });

    test('starts a work later, even when idle', () async {
      final done = queue.run(job('first'));
      expect(log, isEmpty);

      await done;
      expect(log, ['first starts', 'first ends']);
    });

    test('with startsAtOnce, starts a work at once when idle', () async {
      queue = SerialQueue(startsAtOnce: true);

      final first = queue.run(job('first'));
      expect(log.first, 'first starts');

      final second = queue.run(job('second'));
      expect(log, isNot(contains('second starts')));

      await Future.wait([first, second]);
      expect(
        log,
        ['first starts', 'first ends', 'second starts', 'second ends'],
      );
    });

    test('starts a waiting work before the previous caller resumes', () async {
      final first = queue.run(job('first'));
      final resumed = first.then((_) => log.add('caller resumes'));
      final second = queue.run(job('second'));

      await Future.wait([resumed, second]);
      expect(
        log.indexOf('second starts'),
        lessThan(log.indexOf('caller resumes')),
      );
    });

    for (final startsAtOnce in [false, true]) {
      test(
          'a work queued by another one waits for it '
          '(startsAtOnce: $startsAtOnce)', () async {
        queue = SerialQueue(startsAtOnce: startsAtOnce);
        late Future<void> inner;

        await queue.run(() async {
          log.add('outer starts');
          inner = queue.run(job('inner'));
          await pumpEventQueue();
          log.add('outer ends');
        });
        await inner;

        expect(
          log,
          ['outer starts', 'outer ends', 'inner starts', 'inner ends'],
        );
      });

      test(
          'a failed work fails its caller and the next one runs '
          '(startsAtOnce: $startsAtOnce)', () async {
        queue = SerialQueue(startsAtOnce: startsAtOnce);

        final thrown = queue.run<void>(() => throw StateError('at once'));
        final rejected =
            queue.run<void>(() => Future.error(StateError('later')));
        final next = queue.run(job('next'));

        await Future.wait([
          expectLater(thrown, throwsStateError),
          expectLater(rejected, throwsStateError),
          next,
        ]);
        expect(log, ['next starts', 'next ends']);
        expect(queue.isIdle, isTrue);
      });
    }

    test('isIdle is true only with no work running or waiting', () async {
      expect(queue.isIdle, isTrue);

      final gate = Completer<void>();
      final first = queue.run(job('first', gate.future));
      final second = queue.run(job('second'));
      expect(queue.isIdle, isFalse);

      gate.complete();
      await first;
      expect(queue.isIdle, isFalse);

      await second;
      expect(queue.isIdle, isTrue);
    });
  });
}
