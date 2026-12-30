// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/peer.dart';
import 'package:crdt_lf_sync/signaling.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/src/services/error_reports/error_codes.dart';

String? _codeOf(SyncFaultKind kind, Object error) =>
    ErrorCodes.ofFault(SyncFault(kind: kind, reason: 'our text', error: error));

ErrorMessage _message(String code) =>
    ErrorMessage(documentId: 'abc123', code: code, message: 'their text');

void main() {
  group('ErrorCodes.ofFault', () {
    test('gives no code to a lost connection, whatever its cause', () {
      for (final error in [
        StateError('unreachable'),
        _message(Protocol.errorInternalError),
      ]) {
        expect(_codeOf(SyncFaultKind.connection, error), isNull);
      }
    });

    test('gives no code to the refusals a user meets in normal use', () {
      for (final code in [
        SignalingProtocol.errorJoinRefused,
        SignalingProtocol.errorRoomFull,
        SignalingProtocol.errorPeerReplaced,
      ]) {
        expect(_codeOf(SyncFaultKind.refusal, _message(code)), isNull);
      }
    });

    test('names the kind of every other fault', () {
      final error = StateError('cause');

      expect(_codeOf(SyncFaultKind.data, error), 'sync.data');
      expect(_codeOf(SyncFaultKind.plugin, error), 'sync.plugin');
      expect(_codeOf(SyncFaultKind.refusal, error), 'sync.refusal');
    });

    test('adds a known code of the error', () {
      expect(
        [
          for (final code in [
            Protocol.errorUnsupportedClient,
            PeerProtocol.errorSamePeerId,
            SignalingProtocol.errorPeerBusy,
          ])
            _codeOf(SyncFaultKind.refusal, _message(code)),
        ],
        [
          'sync.refusal.UNSUPPORTED_CLIENT',
          'sync.refusal.SAME_PEER_ID',
          'sync.refusal.PEER_BUSY',
        ],
      );
      expect(
        _codeOf(
          SyncFaultKind.refusal,
          const SyncIncompatibility(
            code: Protocol.errorUnsupportedProtocolVersion,
            message: 'their text',
          ),
        ),
        'sync.refusal.UNSUPPORTED_PROTOCOL_VERSION',
      );
    });

    test('hides a code that only the other side knows', () {
      expect(
        _codeOf(SyncFaultKind.refusal, _message('ADA_LOVELACE')),
        'sync.refusal.OTHER',
      );
      expect(
        _codeOf(
          SyncFaultKind.data,
          const SyncIncompatibility(code: 'ADA_LOVELACE', message: ''),
        ),
        'sync.data.OTHER',
      );
    });
  });
}
