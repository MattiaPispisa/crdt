// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/peer/common/common.dart';
import 'package:test/test.dart';

void main() {
  group('PeerMessage', () {
    const documentId = 'doc-1';
    final author = PeerId.generate();

    late CRDTDocument document;
    late CRDTFugueTextHandler text;

    setUp(() {
      document = CRDTDocument(peerId: author, documentId: documentId);
      text = CRDTFugueTextHandler(document, 'text')..insert(0, 'hi');
    });

    tearDown(() => document.dispose());

    T roundTrip<T extends Message>(T message) {
      final json =
          jsonDecode(jsonEncode(message.toJson())) as Map<String, dynamic>;
      final decoded = PeerMessage.fromJson(json);
      expect(decoded, isA<T>());
      expect(decoded!.toJson(), message.toJson());
      expect(decoded.toString(), message.toString());
      return decoded as T;
    }

    test('codes are 40 to 42, inside the peer range', () {
      expect(
        PeerMessageType.values.map((type) => type.value),
        [40, 41, 42],
      );
    });

    test('a hello round-trips with every field', () {
      final hello = roundTrip(
        PeerHelloMessage(
          documentId: documentId,
          author: author,
          versionVector: document.getVersionVector(),
          capabilities: SyncCapabilities(
            document.describeBuildCapabilities(),
            complete: true,
          ),
          acceptsFragments: true,
          auth: 'proof',
          maxMessageSize: 4096,
        ),
      );

      expect(hello.author, author);
      expect(hello.versionVector[author], document.getVersionVector()[author]);
      expect(hello.protocolVersion, Protocol.protocolVersion);
      expect(hello.capabilities!.complete, isTrue);
      expect(
        hello.capabilities!.capabilities.byHandlerType.keys,
        contains('CRDTFugueTextHandler'),
      );
      expect(hello.acceptsFragments, isTrue);
      expect(hello.auth, 'proof');
      expect(hello.maxMessageSize, 4096);
    });

    test('a hello leaves out the optional fields it does not have', () {
      final hello = PeerHelloMessage(
        documentId: documentId,
        author: author,
        versionVector: VersionVector({}),
      );

      expect(hello.toJson().keys, {
        'type',
        'documentId',
        'author',
        'versionVector',
        'protocolVersion',
      });
      final decoded = roundTrip(hello);
      expect(decoded.capabilities, isNull);
      expect(decoded.acceptsFragments, isFalse);
      expect(decoded.auth, isNull);
      expect(decoded.maxMessageSize, isNull);
    });

    test('a hello with no version speaks the first protocol version', () {
      final json = PeerHelloMessage(
        documentId: documentId,
        author: author,
        versionVector: VersionVector({}),
      ).toJson()
        ..remove('protocolVersion');

      expect(
        PeerHelloMessage.fromJson(json).protocolVersion,
        Protocol.firstProtocolVersion,
      );
    });

    test('a state round-trips with and without a snapshot', () {
      final changes = document.exportChanges();
      final state = roundTrip(
        PeerStateMessage(documentId: documentId, changes: changes),
      );
      expect(state.snapshot, isNull);
      expect(state.toJson().containsKey('snapshot'), isFalse);
      expect(state.changes.map((change) => change.id), [changes.single.id]);

      final snapshot = document.takeSnapshot();
      text.insert(2, '!');
      final withSnapshot = roundTrip(
        PeerStateMessage(
          documentId: documentId,
          snapshot: snapshot,
          changes: document.exportChanges(),
        ),
      );
      expect(withSnapshot.snapshot!.id, snapshot.id);
      expect(withSnapshot.changes, hasLength(1));
    });

    test('a change round-trips', () {
      final change = document.exportChanges().single;
      final message = roundTrip(
        PeerChangeMessage(documentId: documentId, change: change),
      );
      expect(message.change.id, change.id);
    });

    test('other codes are left to the next decoder', () {
      expect(PeerMessage.fromJson({'type': 39}), isNull);
      expect(PeerMessage.fromJson({'type': 43}), isNull);
      expect(PeerMessage.fromJson({'type': MessageType.ping.value}), isNull);
    });
  });
}
