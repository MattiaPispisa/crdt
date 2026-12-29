// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:typed_data';

import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/common/protocol.dart';
import 'package:test/test.dart';

const _marker = [0x00, 0x43, 0x52, 0x46];
const _min = FrameFragmenter.minFrameSize;
const _header = FrameFragmenter.headerSize;

List<int> _bytes(int length) => List<int>.generate(length, (i) => i % 256);

/// A frame of [length] bytes that starts with the marker of a fragment.
List<int> _markedFrame(int length) =>
    [..._marker, ..._bytes(length - _marker.length)];

/// A fragment built without the [FrameFragmenter].
List<int> _fragment(int id, int index, int count, [int bytes = 1]) {
  final header = ByteData(12)
    ..setUint32(0, id)
    ..setUint32(4, index)
    ..setUint32(8, count);
  return [..._marker, ...header.buffer.asUint8List(), ..._bytes(bytes)];
}

int _field(List<int> fragment, int offset) =>
    ByteData.sublistView(Uint8List.fromList(fragment)).getUint32(offset);

Matcher _throwsReassembly(
  String reason, {
  Object? messageId = anything,
  bool tooLarge = false,
}) =>
    throwsA(
      isA<FragmentReassemblyException>()
          .having(
            (e) => e.message,
            'message',
            allOf(startsWith('[FrameReassembler]'), contains(reason)),
          )
          .having((e) => e.messageId, 'messageId', messageId)
          .having((e) => e.tooLarge, 'tooLarge', tooLarge),
    );

void main() {
  group('FrameFragmenter', () {
    test('writes the header as big-endian 32-bit integers', () {
      final fragmenter = FrameFragmenter(
        maxFrameSize: _min,
        firstMessageId: 0xF1020304,
      );

      final fragments = fragmenter.split([
        ...List.filled(_min - 16, 0x11),
        0xAA,
        0xBB,
      ]).toList();

      expect(fragments, [
        [
          ...[0x00, 0x43, 0x52, 0x46],
          ...[0xF1, 0x02, 0x03, 0x04],
          ...[0x00, 0x00, 0x00, 0x00],
          ...[0x00, 0x00, 0x00, 0x02],
          ...List.filled(_min - 16, 0x11),
        ],
        [
          ...[0x00, 0x43, 0x52, 0x46],
          ...[0xF1, 0x02, 0x03, 0x04],
          ...[0x00, 0x00, 0x00, 0x01],
          ...[0x00, 0x00, 0x00, 0x02],
          ...[0xAA, 0xBB],
        ],
      ]);
    });

    test('defaults to Protocol.maxFrameSize', () {
      expect(FrameFragmenter().maxFrameSize, Protocol.maxFrameSize);
    });

    test('refuses a maxFrameSize below minFrameSize', () {
      expect(_min, 1024);
      expect(
        () => FrameFragmenter(maxFrameSize: _min - 1),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            startsWith('[FrameFragmenter]'),
          ),
        ),
      );
      expect(() => FrameFragmenter.checkMaxFrameSize(_min), returnsNormally);
    });

    test('isFragment reads the marker', () {
      expect(FrameFragmenter.isFragment(_fragment(0, 0, 1)), isTrue);
      expect(FrameFragmenter.isFragment(_marker), isTrue);
      expect(FrameFragmenter.isFragment(_marker.sublist(0, 3)), isFalse);
      expect(FrameFragmenter.isFragment([0x00, 0x43, 0x52, 0x47]), isFalse);
      expect(FrameFragmenter.isFragment(utf8.encode('{"type":1}')), isFalse);
      expect(FrameFragmenter.isFragment(const []), isFalse);
    });

    test('must split a frame over maxFrameSize or that reads as a fragment',
        () {
      final fragmenter = FrameFragmenter(maxFrameSize: 2048);

      expect(fragmenter.mustSplit(_bytes(2048)), isFalse);
      expect(fragmenter.mustSplit(_bytes(2049)), isTrue);
      expect(fragmenter.mustSplit(_markedFrame(20)), isTrue);
    });

    test('fills every fragment up to maxFrameSize but the last', () {
      const chunk = _min - _header;
      final fragmenter = FrameFragmenter(maxFrameSize: _min);

      List<int> sizes(int length) =>
          fragmenter.split(_bytes(length)).map((f) => f.length).toList();

      expect(sizes(chunk), [_min]);
      expect(sizes(chunk + 1), [_min, _header + 1]);
      expect(sizes(chunk * 3), [_min, _min, _min]);
    });

    test('gives each split frame a new message id, 0 after the last one', () {
      final fragmenter = FrameFragmenter(
        maxFrameSize: _min,
        firstMessageId: 0xFFFFFFFE,
      );

      Set<int> ids() =>
          fragmenter.split(_bytes(5000)).map((f) => _field(f, 4)).toSet();

      expect(
        [ids(), ids(), ids(), ids()],
        [
          {0xFFFFFFFE},
          {0xFFFFFFFF},
          {0},
          {1},
        ],
      );
    });
  });

  group('FrameReassembler', () {
    test('defaults to Protocol.maxMessageSize', () {
      expect(FrameReassembler().maxMessageSize, Protocol.maxMessageSize);
    });

    for (final (name, frame, count) in [
      ('an empty frame', <int>[], 1),
      ('a frame below maxFrameSize', _bytes(10), 1),
      ('a frame of maxFrameSize', _bytes(_min), 2),
      ('a frame above maxFrameSize', _bytes(10000), 10),
      ('a small frame with the marker', _markedFrame(20), 1),
      ('a frame of maxFrameSize with the marker', _markedFrame(_min), 2),
    ]) {
      test('joins the fragments of $name', () {
        final reassembler = FrameReassembler();
        final fragments =
            FrameFragmenter(maxFrameSize: _min).split(frame).toList();

        final joined = fragments.map(reassembler.add).toList();

        expect(joined, [...List.filled(count - 1, null), frame]);
        expect(reassembler.pendingBytes, 0);
        expect(reassembler.pendingMessages, 0);
      });
    }

    test('joins interleaved messages by message id', () {
      final fragmenter = FrameFragmenter(maxFrameSize: 2048);
      final a = fragmenter.split(utf8.encode('a' * 5000)).toList();
      final b = fragmenter.split(utf8.encode('b' * 3000)).toList();
      final reassembler = FrameReassembler();

      final joined = [a[0], b[0], a[1], b[1], a[2]]
          .map(reassembler.add)
          .whereType<List<int>>();

      expect(joined.map(utf8.decode), ['b' * 3000, 'a' * 5000]);
    });

    test('refuses data shorter than the header', () {
      final reassembler = FrameReassembler();

      for (final length in [_marker.length, _header - 1]) {
        expect(
          () => reassembler.add(_fragment(5, 0, 1).sublist(0, length)),
          _throwsReassembly('malformed', messageId: -1),
        );
      }
    });

    test('refuses an index that is not below the count', () {
      final reassembler = FrameReassembler();

      for (final (index, count) in [(0, 0), (2, 2), (0xFFFFFFFF, 2)]) {
        expect(
          () => reassembler.add(_fragment(3, index, count)),
          _throwsReassembly('malformed', messageId: 3),
        );
      }
    });

    test('drops a message whose fragments arrive out of order', () {
      final reassembler = FrameReassembler();

      expect(
        () => reassembler.add(_fragment(0, 1, 3)),
        _throwsReassembly('out of order', messageId: 0),
      );

      reassembler.add(_fragment(1, 0, 3));
      expect(
        () => reassembler.add(_fragment(1, 2, 3)),
        _throwsReassembly('out of order', messageId: 1),
      );
      expect(reassembler.pendingMessages, 0);
      expect(reassembler.pendingBytes, 0);

      reassembler.add(_fragment(2, 0, 3));
      expect(
        () => reassembler.add(_fragment(2, 1, 4)),
        _throwsReassembly('out of order', messageId: 2),
      );
    });

    test('drops a message that restarts before its last fragment', () {
      final reassembler = FrameReassembler()..add(_fragment(0, 0, 3));

      expect(
        () => reassembler.add(_fragment(0, 0, 3)),
        _throwsReassembly('restarted', messageId: 0),
      );
      expect(reassembler.pendingMessages, 0);
    });

    test('drops the message that grows past maxMessageSize', () {
      final reassembler = FrameReassembler(maxMessageSize: 10)
        ..add(_fragment(0, 0, 3, 4))
        ..add(_fragment(1, 0, 4, 4));

      expect(
        () => reassembler.add(_fragment(1, 1, 4, 4)),
        _throwsReassembly(
          'larger than 10 bytes',
          messageId: 1,
          tooLarge: true,
        ),
      );

      // The rest of the dropped message is skipped, without an error.
      expect(reassembler.add(_fragment(1, 2, 4, 4)), isNull);
      expect(reassembler.add(_fragment(1, 3, 4, 4)), isNull);
      expect(
        () => reassembler.add(_fragment(1, 1, 4)),
        _throwsReassembly('out of order'),
      );

      // The other message goes on.
      expect(reassembler.pendingBytes, 4);
      expect(reassembler.add(_fragment(0, 1, 3, 4)), isNull);
      expect(reassembler.add(_fragment(0, 2, 3, 2)), hasLength(10));
    });

    test('takes a new message under the id of a dropped one', () {
      final reassembler = FrameReassembler();
      expect(
        () => reassembler.add(_fragment(1, 1, 3)),
        _throwsReassembly('out of order'),
      );

      expect(reassembler.add(_fragment(1, 0, 3)), isNull);
      expect(reassembler.add(_fragment(1, 1, 3)), isNull);
      expect(reassembler.add(_fragment(1, 2, 3)), hasLength(3));

      // The id is no longer a dropped one: a stray fragment is an error.
      expect(
        () => reassembler.add(_fragment(1, 1, 3)),
        _throwsReassembly('out of order'),
      );
    });

    test('holds at most maxPendingMessages unfinished messages', () {
      const limit = FrameReassembler.maxPendingMessages;
      expect(limit, 32);
      final reassembler = FrameReassembler();
      for (var id = 0; id < limit; id++) {
        reassembler.add(_fragment(id, 0, 2));
      }

      expect(
        () => reassembler.add(_fragment(limit, 0, 2)),
        _throwsReassembly('messages in reassembly', messageId: limit),
      );
      expect(reassembler.pendingMessages, limit);
    });

    test('forgets the oldest dropped message past maxPendingMessages', () {
      const limit = FrameReassembler.maxPendingMessages;
      final reassembler = FrameReassembler();
      for (var id = 0; id <= limit; id++) {
        expect(
          () => reassembler.add(_fragment(id, 1, 4)),
          _throwsReassembly('out of order', messageId: id),
        );
      }

      expect(reassembler.add(_fragment(1, 2, 4)), isNull);
      expect(
        () => reassembler.add(_fragment(0, 2, 4)),
        _throwsReassembly('out of order', messageId: 0),
      );
    });
  });
}
