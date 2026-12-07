// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf_sync/src/common/common/codec.dart';
import 'package:crdt_lf_sync/src/common/common/fragment.dart';
import 'package:crdt_lf_sync/src/common/common/message.dart';
import 'package:crdt_lf_sync/src/common/common/outbound_queue.dart';
import 'package:crdt_lf_sync/src/common/common/protocol.dart';
import 'package:test/test.dart';

List<int> _bytes(int length) => List<int>.generate(length, (i) => i % 256);

FragmentMessage _fragment(int id, int index, int count, [int bytes = 1]) =>
    FragmentMessage(
      messageId: id,
      index: index,
      count: count,
      data: _bytes(bytes),
    );

final _codec = JsonMessageCodec<Message>(
  toJson: (message) => message.toJson(),
  fromJson: Message.fromJson,
);

Matcher _throwsReassembly(String reason) => throwsA(
      isA<FragmentReassemblyException>().having(
        (e) => e.toString(),
        'toString',
        allOf(contains('[FragmentReassembler]'), contains(reason)),
      ),
    );

void main() {
  group('Fragmenter', () {
    test('defaults to Protocol.maxFrameSize', () {
      expect(Fragmenter().maxFrameSize, Protocol.maxFrameSize);
    });

    test('refuses a maxFrameSize below minFrameSize', () {
      expect(
        () => Fragmenter(maxFrameSize: Fragmenter.minFrameSize - 1),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            startsWith('[Fragmenter]'),
          ),
        ),
      );
    });

    test('a frame up to maxFrameSize fits', () {
      final fragmenter = Fragmenter(maxFrameSize: 2048);

      expect(fragmenter.fits(_bytes(2048)), isTrue);
      expect(fragmenter.fits(_bytes(2049)), isFalse);
    });

    test('every encoded fragment is at most maxFrameSize', () {
      final fragmenter = Fragmenter(maxFrameSize: Fragmenter.minFrameSize);
      final codec = JsonMessageCodec<Message>(
        toJson: (message) => message.toJson(),
        fromJson: Message.fromJson,
      );

      final fragments = fragmenter.split(_bytes(10000)).toList();

      expect(fragments.length, greaterThan(1));
      for (final fragment in fragments) {
        expect(
          codec.encode(fragment)!.length,
          lessThanOrEqualTo(Fragmenter.minFrameSize),
        );
      }
    });

    test('gives each split frame a new message id', () {
      final fragmenter = Fragmenter(maxFrameSize: 2048);

      final first = fragmenter.split(_bytes(5000)).toList();
      final second = fragmenter.split(_bytes(5000)).toList();

      expect(first.map((f) => f.messageId).toSet(), hasLength(1));
      expect(second.first.messageId, isNot(first.first.messageId));
      expect(first.map((f) => f.index), [0, 1, 2, 3]);
      expect(first.every((f) => f.count == 4), isTrue);
      expect(first.where((f) => f.isLast), [first.last]);
    });

    test('enqueue fragments a large frame only toward a peer that accepts them',
        () async {
      final fragmenter = Fragmenter(maxFrameSize: Fragmenter.minFrameSize);
      final sent = <List<int>>[];
      final queue = OutboundQueue(
        onSend: (data) async => sent.add(data),
        maxBufferSize: 1 << 20,
      );
      final message = Message.error(
        documentId: 'doc',
        code: 'code',
        message: 'x' * 5000,
      );
      final frame = _codec.encode(message)!;

      Future<void> enqueue({required bool peerAcceptsFragments}) =>
          fragmenter.enqueue(
            queue,
            message: message,
            frame: frame,
            codec: _codec,
            peerAcceptsFragments: peerAcceptsFragments,
          );

      await enqueue(peerAcceptsFragments: false);
      expect(sent, [frame]);

      sent.clear();
      await enqueue(peerAcceptsFragments: true);
      expect(sent.length, greaterThan(1));
      expect(sent.map(_codec.decode), everyElement(isA<FragmentMessage>()));
    });

    test('enqueue fails when the codec cannot encode a fragment', () async {
      final codec = JsonMessageCodec<Message>(
        toJson: (message) =>
            message is FragmentMessage ? null : message.toJson(),
        fromJson: Message.fromJson,
      );
      final message = Message.error(
        documentId: 'doc',
        code: 'code',
        message: 'x' * 5000,
      );

      await expectLater(
        Fragmenter(maxFrameSize: Fragmenter.minFrameSize).enqueue(
          OutboundQueue(onSend: (_) async {}, maxBufferSize: 1 << 20),
          message: message,
          frame: codec.encode(message)!,
          codec: codec,
          peerAcceptsFragments: true,
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            startsWith('[Fragmenter]'),
          ),
        ),
      );
    });
  });

  group('FragmentReassembler', () {
    test('defaults to Protocol.maxMessageSize', () {
      expect(FragmentReassembler().maxMessageSize, Protocol.maxMessageSize);
    });

    test('joins the fragments of the Fragmenter back into the frame', () {
      final frame = _bytes(200000);
      final reassembler = FragmentReassembler();

      List<int>? joined;
      for (final fragment in Fragmenter().split(frame)) {
        expect(joined, isNull);
        joined = reassembler.add(fragment);
      }

      expect(joined, frame);
      expect(reassembler.pendingBytes, 0);
      expect(reassembler.pendingMessages, 0);
    });

    test('joins interleaved messages by message id', () {
      final fragmenter = Fragmenter(maxFrameSize: 2048);
      final a = fragmenter.split(utf8.encode('a' * 5000)).toList();
      final b = fragmenter.split(utf8.encode('b' * 3000)).toList();
      final reassembler = FragmentReassembler();

      final joined = <List<int>>[];
      for (var i = 0; i < a.length; i++) {
        for (final fragment in [a[i], if (i < b.length) b[i]]) {
          final frame = reassembler.add(fragment);
          if (frame != null) joined.add(frame);
        }
      }

      expect(joined.map(utf8.decode), ['b' * 3000, 'a' * 5000]);
    });

    test('join decodes the whole frame of the last fragment', () {
      final message = Message.error(
        documentId: 'doc',
        code: 'code',
        message: 'x' * 5000,
      );
      final reassembler = FragmentReassembler();

      final joined = Fragmenter(maxFrameSize: Fragmenter.minFrameSize)
          .split(_codec.encode(message)!)
          .map((fragment) => reassembler.join(fragment, _codec))
          .toList();

      expect(joined.where((j) => j != null), hasLength(1));
      expect(joined.last!.frame, _codec.encode(message));
      expect(joined.last!.message!.toJson(), message.toJson());
    });

    test('join refuses a whole frame that is a fragment again', () {
      final inner = _codec.encode(_fragment(7, 0, 2))!;

      expect(
        () => FragmentReassembler().join(
          FragmentMessage(messageId: 1, index: 0, count: 1, data: inner),
          _codec,
        ),
        _throwsReassembly('is a fragment again'),
      );
    });

    test('a one-fragment message is joined at once', () {
      expect(FragmentReassembler().add(_fragment(0, 0, 1, 3)), _bytes(3));
    });

    test('drops a malformed fragment', () {
      final reassembler = FragmentReassembler();

      for (final (index, count) in [(0, 0), (-1, 2), (2, 2)]) {
        expect(
          () => reassembler.add(_fragment(0, index, count)),
          _throwsReassembly('malformed'),
        );
      }
    });

    test('drops a message whose fragments arrive out of order', () {
      final reassembler = FragmentReassembler();

      expect(
        () => reassembler.add(_fragment(0, 1, 3)),
        _throwsReassembly('out of order'),
      );

      reassembler.add(_fragment(1, 0, 3));
      expect(
        () => reassembler.add(_fragment(1, 2, 3)),
        _throwsReassembly('out of order'),
      );
      expect(reassembler.pendingMessages, 0);
      expect(reassembler.pendingBytes, 0);

      reassembler.add(_fragment(2, 0, 3));
      expect(
        () => reassembler.add(_fragment(2, 1, 4)),
        _throwsReassembly('out of order'),
      );
    });

    test('drops a message that restarts before its last fragment', () {
      final reassembler = FragmentReassembler()..add(_fragment(0, 0, 3));

      expect(
        () => reassembler.add(_fragment(0, 0, 3)),
        throwsA(
          isA<FragmentReassemblyException>()
              .having((e) => e.messageId, 'messageId', 0),
        ),
      );
      expect(reassembler.pendingMessages, 0);
    });

    test('drops the message that grows past maxMessageSize', () {
      final reassembler = FragmentReassembler(maxMessageSize: 10)
        ..add(_fragment(0, 0, 3, 4))
        ..add(_fragment(1, 0, 3, 4));

      expect(
        () => reassembler.add(_fragment(1, 1, 3, 4)),
        _throwsReassembly('larger than 10 bytes'),
      );

      // The rest of the dropped message is skipped, without an error.
      expect(reassembler.add(_fragment(1, 2, 3, 4)), isNull);
      expect(
        () => reassembler.add(_fragment(1, 1, 3)),
        _throwsReassembly('out of order'),
      );

      // The other message goes on.
      expect(reassembler.pendingBytes, 4);
      expect(reassembler.add(_fragment(0, 1, 3, 4)), isNull);
      expect(reassembler.add(_fragment(0, 2, 3, 2)), hasLength(10));
    });

    test('holds at most maxPendingMessages unfinished messages', () {
      final reassembler = FragmentReassembler();
      for (var id = 0; id < FragmentReassembler.maxPendingMessages; id++) {
        reassembler.add(_fragment(id, 0, 2));
      }

      expect(
        () => reassembler.add(
          _fragment(FragmentReassembler.maxPendingMessages, 0, 2),
        ),
        _throwsReassembly('messages in reassembly'),
      );
      expect(
        reassembler.pendingMessages,
        FragmentReassembler.maxPendingMessages,
      );
    });
  });
}
