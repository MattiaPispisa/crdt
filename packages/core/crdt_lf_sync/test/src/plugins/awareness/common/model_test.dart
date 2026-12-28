// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/central_client.dart';
import 'package:test/test.dart';

import '../../../utils/awareness.dart';

void main() {
  const ada = ClientAwareness(clientId: 'a', metadata: {'name': 'Ada'});
  const bob = ClientAwareness(clientId: 'b', metadata: {'name': 'Bob'});

  group('ClientAwareness', () {
    test('is equal to one with the same id and metadata map', () {
      ClientAwareness of(String id) =>
          ClientAwareness(clientId: id, metadata: ada.metadata);

      expect(of('a'), ada);
      expect(of('a').hashCode, ada.hashCode);
      expect(of('b'), isNot(ada));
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
