// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:test/test.dart';

import '../conformance/handler_conformance.dart';

void main() {
  runHandlerConformanceTests(
    spec: CRDTPNCounterHandler.spec('counter', scale: 2),
    read: (counter) => counter.value,
    edit: (counter, random, token) {
      final units = random.nextInt(50) + 1;
      if (random.nextBool()) {
        counter.increment(units);
      } else {
        counter.decrement(units);
      }
    },
  );

  group('CRDTPNCounterHandler', () {
    late CRDTDocument doc;

    setUp(() {
      doc = CRDTDocument(peerId: PeerId.generate());
    });

    CRDTPNCounterHandler counter(
      BaseCRDTDocument doc, {
      String id = 'counter',
      int scale = 0,
    }) =>
        CRDTPNCounterHandler(doc, id, handlerType: 'counter', scale: scale);

    test('reads zero in its scale before any write', () {
      expect(counter(doc, scale: 2).value, const PNCounterValue(0, 2));
    });

    test('sums the increments and the decrements', () {
      final votes = counter(doc)
        ..increment(3)
        ..increment()
        ..decrement(2)
        ..decrement();

      expect(votes.value, const PNCounterValue(1, 0));
    });

    test('keeps every concurrent increment', () {
      final other = CRDTDocument(peerId: PeerId.generate());
      final a = counter(doc)..increment(10);
      final b = counter(other)
        ..increment(4)
        ..decrement();

      other.importChanges(doc.exportChanges());
      doc.importChanges(other.exportChanges());

      expect(a.value, const PNCounterValue(13, 0));
      expect(b.value, const PNCounterValue(13, 0));
    });

    test('writes an increment under a kind of its own', () {
      counter(doc).increment(300);

      final change = doc.exportChanges().single;
      final envelope = OperationEnvelopeCodec.decode(change.payloadBytes());
      expect(envelope.kind, greaterThan(OperationType.kindMove));
    });

    group('another scale', () {
      test('is another format to the handshake', () {
        counter(doc, id: 'cents', scale: 2);
        final other = CRDTDocument(peerId: PeerId.generate());
        counter(other, id: 'cents');

        expect(
          doc.describeBuildCapabilities()['counter'],
          isNot(other.describeBuildCapabilities()['counter']),
        );
      });

      test('cannot read a change written in it', () {
        counter(doc, scale: 2).increment(1250);
        final other = CRDTDocument(peerId: PeerId.generate());
        final remote = counter(other);
        other.importChanges(doc.exportChanges());

        expect(
          () => remote.value,
          throwsA(isA<UnknownOperationKindException>()),
        );
      });

      test('cannot read a snapshot written in it', () {
        counter(doc, scale: 2).increment(1250);
        final other = CRDTDocument(peerId: PeerId.generate())
          ..importSnapshot(doc.takeSnapshot());

        expect(
          () => counter(other).value,
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              'PN-counter snapshot in scale 2, counter in scale 0',
            ),
          ),
        );
      });
    });

    test('a decrement and a large value travel to another peer', () {
      counter(doc)
        ..decrement(1000)
        ..increment(1099511627776);

      final other = CRDTDocument(peerId: PeerId.generate());
      final remote = counter(other);
      other.importChanges(doc.exportChanges());

      expect(remote.value, const PNCounterValue(1099511627776 - 1000, 0));
    });

    test('a negative value survives a snapshot', () {
      counter(doc).decrement(42);
      final snapshot = doc.takeSnapshot();

      final other = CRDTDocument(peerId: PeerId.generate())
        ..importSnapshot(snapshot);

      expect(counter(other).value, const PNCounterValue(-42, 0));
    });

    test('a transaction stores its increments as one operation', () {
      final cart = counter(doc);
      doc.runInTransaction(() {
        cart
          ..increment(5)
          ..decrement(2)
          ..increment(10);
      });

      expect(cart.operations(), hasLength(1));
      expect(cart.value, const PNCounterValue(13, 0));
    });

    test('an undo takes back its own increment only', () {
      final other = CRDTDocument(peerId: PeerId.generate());
      final local = counter(doc);
      final undo = CRDTUndoManager(doc)..track(local);
      local.increment(7);
      counter(other).increment(5);
      doc.importChanges(other.exportChanges());

      undo.undo();

      expect(local.value, const PNCounterValue(5, 0));
    });

    test('a counter in a container keeps its scale on another peer', () {
      final spec = CRDTPNCounterHandler.spec('price', scale: 2);
      CRDTORMapRefHandler(doc, 'cart').child('total', spec).increment(1250);

      final other = CRDTDocument(peerId: PeerId.generate())..register(spec);
      final cart = CRDTORMapRefHandler(other, 'cart');
      other.importChanges(doc.exportChanges());

      final total = cart.getRefAs<CRDTPNCounterHandler>('total');
      expect(total?.value, const PNCounterValue(1250, 2));
      expect(total?.value.toDouble(), 12.5);
    });

    test('refuses units past the safe integer range', () {
      final big = counter(doc)
        ..increment(9007199254740991)
        ..decrement(9007199254740991);

      expect(() => big.increment(9007199254740992), throwsRangeError);
      expect(
        () => big.decrement(9007199254740992),
        throwsA(
          isA<RangeError>()
              .having((e) => e.invalidValue, 'invalidValue', 9007199254740992),
        ),
      );
      expect(big.operations(), hasLength(2));
    });

    test('a transaction past the safe range stays readable everywhere', () {
      final big = counter(doc);
      doc.runInTransaction(() {
        big
          ..increment(9007199254740991)
          ..increment();
      });

      final other = CRDTDocument(peerId: PeerId.generate());
      final remote = counter(other);
      other.importChanges(doc.exportChanges());

      expect(big.operations(), hasLength(2));
      expect(remote.operations(), hasLength(2));
    });

    test('an undo of zero units writes nothing', () {
      final idle = counter(doc)..increment(0);

      expect(idle.invert(idle.operations().single), isEmpty);
    });

    group('decoding refuses a broken add', () {
      final outOfRange = BytesBuilder()..addByte(0);
      UVarint.write(9007199254740992, outOfRange);
      final cases = <(String, List<int>, String)>[
        ('an empty body', [], 'Truncated PN-counter add'),
        ('a sign byte past 1', [2, 5], 'Bad sign in PN-counter add'),
        ('minus zero', [1, 0], 'Bad sign in PN-counter add'),
        (
          'bytes after the units',
          [0, 5, 0xFF],
          'Trailing bytes after PN-counter add',
        ),
        (
          'a magnitude that wraps a 64-bit int',
          [0, ...List.filled(9, 0x80), 0x01],
          'PN-counter add out of range',
        ),
        (
          'units past 2^53 - 1',
          outOfRange.toBytes(),
          'PN-counter add out of the safe range',
        ),
      ];
      for (final (name, body, message) in cases) {
        test(name, () {
          final decode = counter(doc).operationDecoders.values.single;

          expect(
            () => decode(Uint8List.fromList(body)),
            throwsA(
              isA<FormatException>()
                  .having((e) => e.message, 'message', message),
            ),
          );
        });
      }
    });

    test('refuses a snapshot cut short', () {
      counter(doc).increment();
      final whole = doc.takeSnapshot();
      // The blob version byte, and nothing after it.
      final cut = Snapshot(
        id: whole.id,
        versionVector: whole.versionVector,
        data: {
          'counter': Uint8List.fromList([1]),
        },
      );

      final other = CRDTDocument(peerId: PeerId.generate())
        ..importSnapshot(cut);

      expect(
        () => counter(other).value,
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Truncated PN-counter snapshot'),
          ),
        ),
      );
    });

    test('refuses a scale outside 0..maxScale', () {
      expect(() => counter(doc, scale: -1), throwsRangeError);
      expect(
        () => CRDTPNCounterHandler.spec(
          'counter',
          scale: CRDTPNCounterHandler.maxScale + 1,
        ),
        throwsRangeError,
      );
      expect(
        counter(doc, scale: CRDTPNCounterHandler.maxScale).scale,
        CRDTPNCounterHandler.maxScale,
      );
    });
  });
}
