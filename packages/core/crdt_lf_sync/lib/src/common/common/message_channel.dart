// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/compressor.dart';
import 'package:crdt_lf_sync/src/common/common/frame_channel.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/common/message.dart';
import 'package:crdt_lf_sync/src/common/common/protocol.dart';

/// Reads the messages of one connection.
class MessageChannel {
  /// Reads the messages of [frames] with [codec].
  const MessageChannel({required this.frames, required this.codec});

  /// The frames of the connection.
  final FrameChannel frames;

  /// Encodes and decodes the messages.
  final CompressedCodec<Message> codec;

  /// Reads incoming [data] and records the activity.
  ///
  /// An [OpeningMessage] sets [FrameChannel.peerJoinsFragments].
  ReceivedFrame receive(List<int> data) {
    final List<int>? frame;
    try {
      frame = frames.receive(data);
    } on FragmentReassemblyException catch (error, stackTrace) {
      return DroppedFragments(error, stackTrace);
    }
    if (frame == null) {
      return const IncompleteFrame();
    }

    final Message? message;
    try {
      message = codec.decode(frame);
    } catch (error, stackTrace) {
      return UnreadableFrame(codec.tryFrameOf(frame), error, stackTrace);
    }
    if (message == null) {
      return UnknownFrame(codec.tryFrameOf(frame));
    }
    if (message case final OpeningMessage opening) {
      frames.peerJoinsFragments = opening.acceptsFragments;
    }
    return ReceivedMessage(message);
  }
}

/// What [MessageChannel.receive] read.
sealed class ReceivedFrame {
  const ReceivedFrame();
}

/// A whole message.
final class ReceivedMessage extends ReceivedFrame {
  /// Gives [message].
  const ReceivedMessage(this.message);

  /// The message.
  final Message message;
}

/// A fragment of a message that is not complete yet, or that was dropped.
final class IncompleteFrame extends ReceivedFrame {
  /// Gives nothing to read.
  const IncompleteFrame();
}

/// A fragmented message dropped with [error].
final class DroppedFragments extends ReceivedFrame {
  /// Gives why the message was dropped.
  const DroppedFragments(this.error, this.stackTrace);

  /// Why the message was dropped.
  final FragmentReassemblyException error;

  /// Where [error] was thrown.
  final StackTrace stackTrace;

  /// The error that tells the sender, for [documentId].
  Message reply(String documentId) => Message.error(
        documentId: documentId,
        code: error.tooLarge
            ? Protocol.errorMessageTooLarge
            : Protocol.errorInvalidMessage,
        message: error.message,
      );
}

/// A frame that threw [error] while it was read.
final class UnreadableFrame extends ReceivedFrame {
  /// Gives [frame] and its error.
  const UnreadableFrame(this.frame, this.error, this.stackTrace);

  /// The frame, decompressed when it can be.
  final List<int> frame;

  /// What the codec or the compressor threw.
  final Object error;

  /// Where [error] was thrown.
  final StackTrace stackTrace;
}

/// A frame that no codec recognizes.
final class UnknownFrame extends ReceivedFrame {
  /// Gives [frame].
  const UnknownFrame(this.frame);

  /// The frame, decompressed when it can be.
  final List<int> frame;

  /// The type code of the message, `null` when it cannot be read.
  int? get type => Message.getTypeOrNull(frame);
}
