// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/src/common/common/frame_channel.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/common/liveness.dart';
import 'package:crdt_lf_sync/src/common/common/outbound_queue.dart';
import 'package:crdt_lf_sync/src/common/common/protocol.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import '../utils/fake_connection.dart';

const _timeout = Duration(seconds: 10);
const _min = FrameFragmenter.minFrameSize;
const _marker = [0x00, 0x43, 0x52, 0x46];

List<int> _bytes(int length) => List<int>.generate(length, (i) => i % 256);

/// Lets the write that waits on [connection] go, holds the next one, and
/// waits for it.
Future<void> _release(FakeTransportConnection connection) {
  final sending = connection.sends.first;
  final gate = connection.gate!;
  connection.gate = Completer<void>();
  gate.complete();
  return sending;
}

void main() {
  group('FrameChannel', () {
    late List<List<int>> sent;

    setUp(() => sent = []);

    FrameChannel channel({
      Future<void> Function(List<int> data)? onSend,
      int maxBufferSize = Protocol.maxBufferSize,
      int maxMessageSize = Protocol.maxMessageSize,
      bool peerJoinsFragments = true,
      bool extendsTimeoutOnUpload = false,
    }) =>
        FrameChannel(
          onSend: onSend ?? (data) async => sent.add(data),
          timeout: _timeout,
          maxBufferSize: maxBufferSize,
          maxFrameSize: _min,
          maxMessageSize: maxMessageSize,
          peerJoinsFragments: peerJoinsFragments,
          extendsTimeoutOnUpload: extendsTimeoutOnUpload,
        );

    test('defaults to the Protocol sizes and to whole frames', () {
      final defaults = FrameChannel(onSend: (_) async {}, timeout: _timeout);

      expect(defaults.maxMessageSize, Protocol.maxMessageSize);
      expect(defaults.peerJoinsFragments, isFalse);
    });

    test('refuses a maxFrameSize below the minimum', () {
      expect(
        () => FrameChannel(
          onSend: (_) async {},
          timeout: _timeout,
          maxFrameSize: _min - 1,
        ),
        throwsArgumentError,
      );
    });

    test('splits a large frame only once the peer joins fragments', () async {
      final frame = _bytes(5000);
      final sender = channel(peerJoinsFragments: false);

      await sender.send(frame);
      expect(sent, [frame]);

      sent.clear();
      sender.peerJoinsFragments = true;
      await sender.send(frame);

      expect(sent, hasLength(5));
      expect(sent.every(FrameFragmenter.isFragment), isTrue);
      expect(sent.every((data) => data.length <= _min), isTrue);
    });

    test('sends a frame up to maxFrameSize whole', () async {
      final frame = _bytes(_min);

      await channel().send(frame);

      expect(sent, [frame]);
    });

    test('a frame that starts with the marker arrives as it was sent',
        () async {
      final sender = channel();
      final receiver = channel();

      for (final length in [20, _min]) {
        sent.clear();
        final frame = [..._marker, ..._bytes(length - _marker.length)];

        await sender.send(frame);

        expect(sent.map(receiver.receive).toList().last, frame);
      }
    });

    test('an urgent frame goes between two fragments', () async {
      final transport = FakeTransportConnection()..gate = Completer<void>();
      final sender = channel(onSend: transport.send);
      final ordered = [1];
      final urgent = [2];
      // Reads as a fragment, so it goes as one fragment.
      final urgentMarked = [..._marker, 3];

      final sending = transport.sends.first;
      final sends = [sender.send(_bytes(_min + 1)), sender.send(ordered)];
      await sending;
      sends
        ..add(sender.send(urgent, urgent: true))
        ..add(sender.send(urgentMarked, urgent: true));
      for (var i = 0; i < 4; i++) {
        await _release(transport);
      }
      transport.gate!.complete();
      await Future.wait(sends);

      expect(transport.sent, hasLength(5));
      expect(transport.sent[1], urgent);
      expect(transport.sent[2].last, 3);
      expect(transport.sent[4], ordered);
      final receiver = channel();
      expect(
        transport.sent.map(receiver.receive),
        [null, urgent, urgentMarked, _bytes(_min + 1), ordered],
      );
    });

    test('a frame over maxBufferSize passes only when it is split', () async {
      final frame = _bytes(10000);
      await channel(maxBufferSize: 2048).send(frame);
      final receiver = channel();
      expect(sent.map(receiver.receive).toList().last, frame);

      final whole = channel(maxBufferSize: 2048, peerJoinsFragments: false);
      expect(
        () => whole.send(frame),
        throwsA(isA<OutboundBufferOverflow>()),
      );
    });

    test(
        'receive returns a whole frame as is, and null for a fragment that '
        'leaves its frame incomplete', () async {
      final frame = _bytes(2500);
      await channel().send(frame);
      // Fragments are read whatever the other side joins.
      final receiver = channel(peerJoinsFragments: false);

      expect(receiver.receive([1, 2, 3]), [1, 2, 3]);
      expect(sent.map(receiver.receive), [null, null, frame]);
    });

    test('receive drops a fragmented frame over maxMessageSize', () async {
      await channel().send(_bytes(2500));
      final receiver = channel(maxMessageSize: 2000);
      expect(receiver.maxMessageSize, 2000);

      expect(receiver.receive(sent[0]), isNull);
      expect(
        () => receiver.receive(sent[1]),
        throwsA(
          isA<FragmentReassemblyException>()
              .having((e) => e.tooLarge, 'tooLarge', isTrue),
        ),
      );
      expect(receiver.receive(sent[2]), isNull);
    });

    test('close drops what waits and refuses the next send', () async {
      final transport = FakeTransportConnection()..gate = Completer<void>();
      final sender = channel(onSend: transport.send);
      final sending = transport.sends.first;
      final sends = [
        sender.send(_bytes(5000)),
        sender.send([1]),
      ];
      await sending;

      sender.close();
      transport.gate!.complete();
      await Future.wait(sends);
      // Nothing else goes.
      await pumpEventQueue();

      expect(transport.sent, hasLength(1));
      expect(() => sender.send([2]), throwsStateError);
    });

    group('liveness', () {
      const moment = Duration(milliseconds: 1);
      // Takes ten seconds to upload.
      const upload = Liveness.minUploadRate * 10;

      /// Expects [link] to expire right after [after], not before.
      void expectExpiresAfter(
        FakeAsync async,
        FrameChannel link,
        Duration after,
      ) {
        async.elapse(after);
        expect(link.isExpired, isFalse);
        async.elapse(moment);
        expect(link.isExpired, isTrue);
      }

      test('touch and any received data renew it', () {
        fakeAsync((async) {
          final link = channel();
          final start = link.lastActivity;
          final fragment =
              FrameFragmenter(maxFrameSize: _min).split(_bytes(5000)).first;

          for (final signOfLife in <void Function()>[
            link.touch,
            () => link.receive([1]),
            () => link.receive(fragment),
            () => expect(
                  () => link.receive(_marker),
                  throwsA(isA<FragmentReassemblyException>()),
                ),
          ]) {
            async.elapse(_timeout);
            signOfLife();
          }

          expect(link.lastActivity, start.add(_timeout * 4));
          expectExpiresAfter(async, link, _timeout);
        });
      });

      test('a large upload extends the timeout, split or whole', () {
        for (final joins in [true, false]) {
          fakeAsync((async) {
            final link = channel(
              peerJoinsFragments: joins,
              extendsTimeoutOnUpload: true,
            );
            unawaited(link.send(_bytes(upload)));

            expectExpiresAfter(
              async,
              link,
              _timeout + const Duration(seconds: 10),
            );
          });
        }
      });

      test('a small frame does not extend the timeout', () {
        fakeAsync((async) {
          final link = channel(extendsTimeoutOnUpload: true);
          unawaited(link.send(_bytes(_min)));

          expectExpiresAfter(async, link, _timeout);
        });
      });

      test('no upload extends the timeout by default', () {
        fakeAsync((async) {
          final link = channel();
          unawaited(link.send(_bytes(upload)));

          expectExpiresAfter(async, link, _timeout);
        });
      });
    });
  });
}
