// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/src/common/client/handshake_gate.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

void main() {
  group('HandshakeGate', () {
    test('starts inactive', () {
      final gate = HandshakeGate();

      expect(gate.isActive, isFalse);
      expect(gate.inProgress, isFalse);
      expect(gate.pending, isNull);
      expect(gate.completed, completion(isFalse));
    });

    test('succeed wins the race against the timeout', () async {
      final gate = HandshakeGate();

      final result = gate.perform(
        send: () async {
          // Reply arrives before the (long) timeout could fire.
          scheduleMicrotask(gate.succeed);
        },
        timeout: const Duration(seconds: 10),
      );

      expect(await result, isTrue);
      expect(gate.completed, completion(isTrue));
      // A resolved handshake stays active until reset.
      expect(gate.isActive, isTrue);
      expect(gate.inProgress, isFalse);
      expect(gate.pending, isNull);
    });

    test('resolves false when the timeout wins', () async {
      final gate = HandshakeGate();

      final result = await gate.perform(
        send: () async {},
        timeout: Duration.zero,
      );

      expect(result, isFalse);
      expect(gate.completed, completion(isFalse));
    });

    test('timedOut tells a timeout from a failed send', () async {
      final gate = HandshakeGate();
      expect(gate.timedOut, isFalse);

      await gate.perform(send: () async {}, timeout: Duration.zero);
      expect(gate.timedOut, isTrue);

      await gate.perform(
        send: () async => throw StateError('boom'),
        timeout: const Duration(seconds: 10),
      );
      expect(gate.timedOut, isFalse);
    });

    test('a timed out perform does not block the next one', () async {
      final gate = HandshakeGate();

      expect(
        await gate.perform(send: () async {}, timeout: Duration.zero),
        isFalse,
      );
      expect(gate.inProgress, isFalse);
      expect(gate.pending, isNull);

      // A late reply to the timed out attempt changes nothing.
      gate.succeed();
      expect(gate.completed, completion(isFalse));

      final next = gate.perform(
        send: () async => scheduleMicrotask(gate.succeed),
        timeout: const Duration(seconds: 10),
      );
      expect(await next, isTrue);
    });

    test('progress restarts the timeout, silence still ends the attempt', () {
      fakeAsync((async) {
        final gate = HandshakeGate();
        bool? result;
        unawaited(
          gate
              .perform(
                send: () async {},
                timeout: const Duration(milliseconds: 100),
              )
              .then((value) => result = value),
        );

        for (var i = 0; i < 5; i++) {
          async.elapse(const Duration(milliseconds: 80));
          gate.progress();
        }
        async.elapse(const Duration(milliseconds: 99));
        expect(result, isNull);

        async.elapse(const Duration(milliseconds: 2));
        expect(result, isFalse);
      });
    });

    test('resolves false when send throws', () async {
      final gate = HandshakeGate();

      final result = await gate.perform(
        send: () async => throw StateError('boom'),
        timeout: const Duration(seconds: 10),
      );

      expect(result, isFalse);
      expect(gate.completed, completion(isFalse));
    });

    test('pending exposes the in-flight future while in progress', () async {
      final gate = HandshakeGate();

      final result = gate.perform(
        send: () async {},
        timeout: const Duration(seconds: 10),
      );

      expect(gate.inProgress, isTrue);
      final pending = gate.pending;
      expect(pending, isNotNull);

      gate.succeed();

      expect(await pending!, isTrue);
      expect(await result, isTrue);
    });

    test('reset fails an in-flight handshake and clears the gate', () async {
      final gate = HandshakeGate();

      final result = gate.perform(
        send: () async {},
        timeout: const Duration(seconds: 10),
      );

      gate.reset();

      expect(await result, isFalse);
      expect(gate.isActive, isFalse);
      expect(gate.inProgress, isFalse);
      expect(gate.pending, isNull);
    });

    test('succeed is a no-op when no handshake is in flight', () {
      final gate = HandshakeGate();

      // Must not throw with no active completer.
      expect(gate.succeed, returnsNormally);
      expect(gate.isActive, isFalse);
    });

    test('a duplicate succeed does not throw', () async {
      final gate = HandshakeGate();

      final result = gate.perform(
        send: () async {},
        timeout: const Duration(seconds: 10),
      );

      gate.succeed();
      // A late/duplicate reply must not throw on the resolved completer.
      expect(gate.succeed, returnsNormally);
      expect(await result, isTrue);
    });
  });
}
