// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf_sync/central_server.dart';
import 'package:test/test.dart';

void main() {
  group('AwarenessMessage', () {
    const documentId = 'doc';

    // The numbers are on the wire: an older build reads them.
    final wireForms = <AwarenessMessage, Map<String, dynamic>>{
      const AwarenessUpdateMessage(
        documentId: documentId,
        state: ClientAwareness(
          clientId: 'a',
          metadata: {
            'name': 'Ada',
            'selection': [1, 2],
          },
        ),
      ): {
        'type': 100,
        'documentId': documentId,
        'state': {
          'clientId': 'a',
          'metadata': {
            'name': 'Ada',
            'selection': [1, 2],
          },
        },
      },
      const AwarenessQueryMessage(documentId: documentId): {
        'type': 101,
        'documentId': documentId,
      },
      const AwarenessStateMessage(
        documentId: documentId,
        awareness: DocumentAwareness(
          documentId: documentId,
          states: {
            'a': ClientAwareness(clientId: 'a', metadata: {'name': 'Ada'}),
            'b': ClientAwareness(clientId: 'b', metadata: {}),
          },
        ),
      ): {
        'type': 102,
        'documentId': documentId,
        'awareness': {
          'documentId': documentId,
          'states': {
            'a': {
              'clientId': 'a',
              'metadata': {'name': 'Ada'},
            },
            'b': {'clientId': 'b', 'metadata': <String, dynamic>{}},
          },
        },
      },
    };
    for (final MapEntry(key: message, value: json) in wireForms.entries) {
      test('${message.type} is written and read back', () {
        final wire = message.serialize();
        expect(jsonDecode(wire), json);

        final restored = AwarenessMessage.fromJson(
          jsonDecode(wire) as Map<String, dynamic>,
        )!;
        expect(restored.type, message.type);
        expect(restored.toJson(), json);
      });
    }

    test('a type outside its range is not read', () {
      for (final type in [99, 103]) {
        expect(
          AwarenessMessage.fromJson({'type': type, 'documentId': documentId}),
          isNull,
        );
      }
    });
  });
}
