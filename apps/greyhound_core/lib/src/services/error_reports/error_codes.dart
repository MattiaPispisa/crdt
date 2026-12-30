// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/peer.dart';
import 'package:crdt_lf_sync/signaling.dart';

import 'package:greyhound_core/src/services/error_reports/error_report.dart';

abstract final class ErrorCodes {
  static const roomList = 'room.list';
  static const roomClose = 'room.close';
  static const roomDelete = 'room.delete';
  static const roomKeyRead = 'room.key.read';
  static const roomKeyCreate = 'room.key.create';
  static const roomKeySave = 'room.key.save';
  static const roomStorage = 'room.storage';
  static const export = 'export';
  static const uncaught = ErrorReport.uncaughtCode;

  static String? ofFault(SyncFault fault) {
    final code = switch (fault.error) {
      ErrorMessage(:final code) || SyncIncompatibility(:final code) => code,
      _ => null,
    };
    final kind = switch (fault.kind) {
      SyncFaultKind.connection => null,
      SyncFaultKind.refusal =>
        _normalRefusals.contains(code) ? null : 'refusal',
      SyncFaultKind.data => 'data',
      SyncFaultKind.plugin => 'plugin',
    };
    if (kind == null) {
      return null;
    }
    return [
      'sync',
      kind,
      if (_knownCodes.contains(code)) code else if (code != null) 'OTHER',
    ].join('.');
  }

  static const _normalRefusals = {
    SignalingProtocol.errorJoinRefused,
    SignalingProtocol.errorRoomFull,
    SignalingProtocol.errorPeerReplaced,
  };

  static const _knownCodes = {
    Protocol.errorHandshakeFailed,
    Protocol.errorConnectionClosed,
    Protocol.errorInvalidMessage,
    Protocol.errorTimeout,
    Protocol.errorInternalError,
    Protocol.errorDocumentNotFound,
    Protocol.errorMessageTooLarge,
    Protocol.errorUnsupportedProtocolVersion,
    Protocol.errorUnsupportedClient,
    PeerProtocol.errorSamePeerId,
    PeerProtocol.errorPeerRefused,
    PeerProtocol.errorConcurrentSnapshot,
    PeerProtocol.errorHelloTooLarge,
    SignalingProtocol.errorRoomFull,
    SignalingProtocol.errorJoinRefused,
    SignalingProtocol.errorPeerReplaced,
    SignalingProtocol.errorPeerNotFound,
    SignalingProtocol.errorPeerBusy,
  };
}
