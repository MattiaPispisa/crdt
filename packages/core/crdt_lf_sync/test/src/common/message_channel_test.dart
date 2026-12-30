// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/frame_channel.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/common/message_channel.dart';
import 'package:crdt_lf_sync/src/relay/common/common.dart';
import 'package:test/test.dart';

import '../utils/peer_ids.dart';

/// Reverses the bytes, and refuses an empty frame.
class _ReversedBytes implements Compressor {
  const _ReversedBytes();

  @override
  List<int> compress(List<int> data) => data.reversed.toList();

  @override
  List<int> decompress(List<int> data) => data.isEmpty
      ? throw const FormatException('empty')
      : data.reversed.toList();
}

void main() {
  group('MessageChannel', () {
    const compressor = _ReversedBytes();
    const ping = PingMessage(documentId: 'doc', timestamp: 7);
    const codec = CompressedCodec<Message>(
      JsonMessageCodec<Message>(toJson: _toJson, fromJson: _fromJson),
      compressor: compressor,
    );
    late MessageChannel channel;

    setUp(() {
      channel = MessageChannel(
        frames: FrameChannel(
          onSend: (_) async {},
          timeout: Protocol.pingTimeout,
          maxMessageSize: 2 * FrameFragmenter.minFrameSize,
        ),
        codec: codec,
      );
    });

    List<List<int>> split(List<int> frame) =>
        FrameFragmenter(maxFrameSize: FrameFragmenter.minFrameSize)
            .split(frame)
            .toList();

    test('gives the message of a whole frame', () {
      final received = channel.receive(codec.encode(ping)!);

      expect(
        received,
        isA<ReceivedMessage>().having(
          (received) => received.message.toJson(),
          'message',
          ping.toJson(),
        ),
      );
    });

    test('gives the message with its last fragment', () {
      final message = PingMessage(documentId: 'd' * 1500, timestamp: 7);
      final fragments = split(codec.encode(message)!);

      expect(fragments, hasLength(2));
      expect(channel.receive(fragments.first), isA<IncompleteFrame>());
      expect(
        channel.receive(fragments.last),
        isA<ReceivedMessage>().having(
          (received) => received.message.documentId,
          'documentId',
          message.documentId,
        ),
      );
    });

    test('gives the error of a fragmented message it drops', () {
      final fragments = split(List.filled(3000, 1));
      final received = fragments.map(channel.receive).toList();

      expect(
        received.whereType<DroppedFragments>().single,
        isA<DroppedFragments>()
            .having((received) => received.error.tooLarge, 'tooLarge', isTrue)
            .having(
              (received) => received.stackTrace.toString(),
              'stackTrace',
              isNotEmpty,
            ),
      );
    });

    test('answers a dropped message with the code of its error', () {
      const tooLarge =
          FragmentReassemblyException(1, 'too large', tooLarge: true);
      const malformed = FragmentReassemblyException(1, 'malformed');

      for (final (error, code) in [
        (tooLarge, Protocol.errorMessageTooLarge),
        (malformed, Protocol.errorInvalidMessage),
      ]) {
        expect(
          DroppedFragments(error, StackTrace.empty).reply('doc').toJson(),
          ErrorMessage(documentId: 'doc', code: code, message: error.message)
              .toJson(),
        );
      }
    });

    test('gives the error and the decompressed bytes of an unreadable frame',
        () {
      final frame = utf8.encode('not json');

      expect(
        channel.receive(compressor.compress(frame)),
        isA<UnreadableFrame>()
            .having((received) => received.frame, 'frame', frame)
            .having(
              (received) => received.error,
              'error',
              isA<FormatException>(),
            ),
      );
    });

    test('gives the bytes as they came when they do not decompress', () {
      expect(
        channel.receive(const []),
        isA<UnreadableFrame>()
            .having((received) => received.frame, 'frame', isEmpty)
            .having(
              (received) => received.error,
              'error',
              isA<FormatException>()
                  .having((error) => error.message, 'message', 'empty'),
            ),
      );
    });

    test('gives the type and the decompressed bytes of an unknown frame', () {
      for (final (json, type) in [('{"type":123}', 123), ('{}', null)]) {
        final frame = utf8.encode(json);

        expect(
          channel.receive(compressor.compress(frame)),
          isA<UnknownFrame>()
              .having((received) => received.frame, 'frame', frame)
              .having((received) => received.type, 'type', type),
        );
      }
    });

    test('learns from an opening message whether the peer joins fragments', () {
      for (final accepts in [true, false]) {
        channel.receive(
          codec.encode(
            RelayHelloMessage(
              documentId: 'doc',
              author: testPeerId(1),
              acceptsFragments: accepts,
            ),
          )!,
        );
        expect(channel.frames.peerJoinsFragments, accepts);
      }
    });
  });
}

Map<String, dynamic> _toJson(Message message) => message.toJson();

Message? _fromJson(Map<String, dynamic> json) => json['type'] is int
    ? RelayMessage.fromJson(json) ?? Message.fromJson(json)
    : null;
