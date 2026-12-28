// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/common/message.dart';
import 'package:crdt_lf_sync/src/common/common/message.dart';
import 'package:test/test.dart';

void main() {
  group('Message', () {
    const documentId = 'doc';

    // The numbers are on the wire: an older build reads them.
    final wireForms = <Message, Map<String, dynamic>>{
      Message.ping(documentId: documentId, timestamp: 1): {
        'type': 5,
        'documentId': documentId,
        'timestamp': 1,
      },
      Message.pong(
        documentId: documentId,
        originalTimestamp: 1,
        responseTimestamp: 2,
      ): {
        'type': 6,
        'documentId': documentId,
        'originalTimestamp': 1,
        'responseTimestamp': 2,
      },
      Message.error(documentId: documentId, code: 'CODE', message: 'why'): {
        'type': 7,
        'documentId': documentId,
        'code': 'CODE',
        'message': 'why',
      },
    };
    for (final MapEntry(key: message, value: json) in wireForms.entries) {
      test('${message.type} is written and read back', () {
        expect(jsonDecode(message.serialize()), json);

        final restored = Message.fromJson(json)!;
        expect(restored.type, message.type);
        expect(restored.toJson(), json);
      });
    }

    test('a ping carries the version vector it reports', () {
      final document = CRDTDocument();
      CRDTListHandler<String>(
        document,
        'list',
        handlerType: 'CRDTListHandler<String>',
      ).insert(0, 'a');
      final versionVector = document.getVersionVector();
      final ping = PingMessage(
        documentId: documentId,
        timestamp: 1,
        versionVector: versionVector,
      );

      final json = jsonDecode(ping.serialize()) as Map<String, dynamic>;
      final restored = Message.fromJson(json)! as PingMessage;

      expect(restored.versionVector!.toBytes(), versionVector.toBytes());
    });
  });

  group('Message.fromJson()', () {
    test('should return null for server-client (sync) type codes', () {
      // Sync-protocol frames are decoded by CentralMessage.fromJson, not here;
      // Message.fromJson stays chainable by returning null for them.
      for (final type in [
        CentralMessageType.handshakeRequest.value,
        CentralMessageType.handshakeResponse.value,
        CentralMessageType.change.value,
        CentralMessageType.changes.value,
        CentralMessageType.documentStatus.value,
        CentralMessageType.documentStatusRequest.value,
      ]) {
        expect(
          Message.fromJson({'type': type, 'documentId': 'd'}),
          isNull,
          reason: 'type $type must not be decoded by Message.fromJson',
        );
      }
    });

    test('should return null for plugin type codes', () {
      expect(Message.fromJson({'type': 100, 'documentId': 'd'}), isNull);
    });
  });

  group('Message.getTypeOrNull()', () {
    test('should read the type code of a serialized core message', () {
      const message = PingMessage(documentId: 'test-doc', timestamp: 1);
      final data = utf8.encode(message.serialize());

      expect(Message.getTypeOrNull(data), MessageType.ping.value);
    });

    test('should read plugin type codes that fromJson cannot decode', () {
      // A plugin message (e.g. awareness uses codes 100+): unknown to the core
      // decoder, but its type code is still reported for diagnostics.
      final data = utf8.encode(jsonEncode({'type': 100, 'documentId': 'd'}));

      expect(Message.fromJson({'type': 100, 'documentId': 'd'}), isNull);
      expect(Message.getTypeOrNull(data), 100);
    });

    test('should return null for a malformed (non-JSON) frame', () {
      expect(Message.getTypeOrNull(utf8.encode('not json')), isNull);
      expect(Message.getTypeOrNull(const [0xff, 0xfe]), isNull);
    });

    test('should return null when type is missing or not an int', () {
      expect(
        Message.getTypeOrNull(utf8.encode(jsonEncode({'documentId': 'd'}))),
        isNull,
      );
      expect(
        Message.getTypeOrNull(utf8.encode(jsonEncode({'type': 'ping'}))),
        isNull,
      );
    });
  });
}
