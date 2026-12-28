// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/protocol.dart';
import 'package:meta/meta.dart';

/// The strings of the faults that every client can report.
@internal
abstract final class ClientStrings {
  static const connectionLost = 'The connection was lost';
  static const connectionFailed = 'The connection failed';
  static const joinFragments = 'join a fragmented message';
  static const readFrame = 'read a frame';

  static String openingTooLarge(int max) =>
      'The opening reply of the other side is larger than '
      'maxMessageSize ($max bytes): raise maxMessageSize';

  static String encodeMessage(Object type) => 'encode a message of type $type';

  static String handleMessage(Object type) => 'handle a message of type $type';

  static String notifyPlugin(String plugin) => 'notify the plugin $plugin';

  static String noOpeningAnswer(String client) =>
      '[$client] no answer to the opening message';

  static String cannotEncode(String client, Object type) =>
      '[$client] cannot send a message of type $type'
      ' that cannot be encoded.'
      ' Have you added the plugin to the client?';

  static String unknownType(String client, int? type) =>
      '[$client] received a message of unknown type $type';

  static String silent(Duration pingTimeout) =>
      'Nothing received for longer than the ping timeout ($pingTimeout)';
}

/// The strings of the faults of a client connected to a server.
@internal
abstract final class SessionClientStrings {
  static const otherProtocolVersion =
      'The server speaks another protocol version';
  static const refusedBuild = 'The server refused this build';
  static const refusedClient = 'The server refused this client';
  static const messageTooLarge =
      'The server dropped a message larger than its maxMessageSize';
  static const unreadableMessage =
      'The server could not read a message of this client';

  static String protocolMismatch(int serverVersion) =>
      'The server speaks protocol version $serverVersion, '
      'this client speaks ${Protocol.protocolVersion}.';
}
