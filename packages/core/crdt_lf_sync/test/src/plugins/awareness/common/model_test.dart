// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf_sync/central_client.dart';
import 'package:test/test.dart';

import '../../../utils/awareness.dart';

void main() {
  const ada = ClientAwareness(clientId: 'a', metadata: {'name': 'Ada'});
  const bob = ClientAwareness(clientId: 'b', metadata: {'name': 'Bob'});

  group('ClientAwareness', () {
    ClientAwareness read([String id = 'a', String line = '2']) =>
        ClientAwareness.fromJson(
          jsonDecode(
            '{"clientId": "$id",'
            ' "metadata": {"cursor": {"lines": [1, $line]}}}',
          ) as Map<String, dynamic>,
        );

    test('two reads of the same JSON are equal, with the same hash', () {
      expect(read(), read());
      expect(read().hashCode, read().hashCode);
    });

    test('differs by its id or a nested value', () {
      expect(read('b'), isNot(read()));
      expect(read('a', '3'), isNot(read()));
    });

    test('copyWith replaces only what it is given', () {
      expect(
        ada.copyWith(clientId: 'c'),
        isClientAwareness(
          const ClientAwareness(clientId: 'c', metadata: {'name': 'Ada'}),
        ),
      );
      expect(
        ada.copyWith(metadata: {'cursor': 1}),
        isClientAwareness(
          const ClientAwareness(clientId: 'a', metadata: {'cursor': 1}),
        ),
      );
    });

    test('a copy does not share its metadata', () {
      ada.copyWith().metadata['name'] = 'Bea';

      expect(ada.metadata, {'name': 'Ada'});
    });
  });

  group('DocumentAwareness', () {
    const both = DocumentAwareness(
      documentId: 'doc',
      states: {'a': ada, 'b': bob},
    );

    test('is equal to one with the same document and clients', () {
      DocumentAwareness of(String id, List<ClientAwareness> clients) =>
          DocumentAwareness(
            documentId: id,
            states: {for (final client in clients) client.clientId: client},
          );

      final renamed = bob.copyWith(metadata: {'name': 'Bea'});
      expect(of('doc', [ada, bob]), both);
      expect(of('other', [ada, bob]), isNot(both));
      expect(of('doc', [ada]), isNot(both));
      expect(both, isNot(of('doc', [ada])));
      expect(of('doc', [ada, bob.copyWith(clientId: 'c')]), isNot(both));
      expect(of('doc', [ada, renamed]), isNot(both));
    });

    test('two reads of the same JSON are equal, with the same hash', () {
      DocumentAwareness read() => DocumentAwareness.fromJson(
            jsonDecode(
              '{"documentId": "doc", "states": {"a":'
              ' {"clientId": "a", "metadata": {"tags": ["x"]}}}}',
            ) as Map<String, dynamic>,
          );

      expect(read(), read());
      expect(read().hashCode, read().hashCode);
    });

    test('an updated or removed client leaves the original as it was', () {
      final original = both.copyWith();
      const moved = ClientAwareness(clientId: 'b', metadata: {'cursor': 1});

      expect(
        original.copyWithUpdatedClient(moved).states,
        {'a': ada, 'b': moved},
      );
      expect(original.copyWithRemovedClient('b').states, {'a': ada});
      expect(original, both);
    });
  });
}
