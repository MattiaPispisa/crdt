// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/relay/common/common.dart';
import 'package:test/test.dart';

void main() {
  group('RelayMessage', () {
    const documentId = 'room-1';

    /// Encodes with [Message.toJson] and decodes with [RelayMessage.fromJson].
    T roundTrip<T extends Message>(T message) {
      final json =
          jsonDecode(jsonEncode(message.toJson())) as Map<String, dynamic>;
      final decoded = RelayMessage.fromJson(json);
      expect(decoded, isA<T>());
      return decoded! as T;
    }

    /// Checks that [message] is [frame] on the wire, and that [frame] is read
    /// as such a message.
    ///
    /// The maps are written by hand: relays in other languages read them.
    T onTheWire<T extends Message>(T message, Map<String, dynamic> frame) {
      expect(message.toJson(), frame);
      final decoded = RelayMessage.fromJson(frame);
      expect(decoded, isA<T>());
      expect(decoded!.toJson(), frame);
      return decoded as T;
    }

    final author = PeerId.generate();

    test('hello', () {
      final decoded = onTheWire(
        RelayHelloMessage(documentId: documentId, author: author),
        {
          'type': 20,
          'documentId': documentId,
          'author': author.toString(),
          'protocolVersion': 1,
        },
      );
      expect(decoded.author, author);
      expect(decoded.protocolVersion, Protocol.protocolVersion);
      expect(decoded.acceptsFragments, isFalse);
    });

    test('hello and welcome from a build without the version still decode', () {
      // Backward compatibility: a 0.8.x peer sends no protocolVersion. It
      // reads as 1, the version those frames actually speak.
      //
      // The literal below is on purpose: it must not follow
      // Protocol.protocolVersion when that moves on, or an old peer would be
      // read as current and accepted.
      final hello = RelayHelloMessage.fromJson({
        'type': 20,
        'documentId': documentId,
        'author': author.toString(),
      });
      expect(hello.protocolVersion, 1);
      expect(Protocol.firstProtocolVersion, 1);

      final welcome = RelayWelcomeMessage.fromJson({
        'type': 21,
        'documentId': documentId,
        'sessionId': 'session-1',
        'changes': <String>[],
        'seq': 0,
        'logLength': 0,
        'compact': false,
      });
      expect(welcome.protocolVersion, 1);
      expect(hello.acceptsFragments, isFalse);
      expect(welcome.acceptsFragments, isFalse);
    });

    test('hello and welcome say that they accept fragments', () {
      final hello = onTheWire(
        RelayHelloMessage(
          documentId: documentId,
          author: author,
          acceptsFragments: true,
        ),
        {
          'type': 20,
          'documentId': documentId,
          'author': author.toString(),
          'protocolVersion': 1,
          'acceptsFragments': true,
        },
      );
      final welcome = onTheWire(
        const RelayWelcomeMessage(
          documentId: documentId,
          sessionId: 'session-1',
          changes: [],
          seq: 0,
          logLength: 0,
          compact: false,
          acceptsFragments: true,
        ),
        {
          'type': 21,
          'documentId': documentId,
          'sessionId': 'session-1',
          'snapshot': null,
          'changes': <String>[],
          'seq': 0,
          'logLength': 0,
          'compact': false,
          'protocolVersion': 1,
          'acceptsFragments': true,
        },
      );

      expect(hello.acceptsFragments, isTrue);
      expect(welcome.acceptsFragments, isTrue);
    });

    test('welcome', () {
      final decoded = onTheWire(
        const RelayWelcomeMessage(
          documentId: documentId,
          sessionId: 'session-1',
          snapshot: 'c25hcA==',
          changes: ['YQ==', 'Yg=='],
          seq: 12,
          logLength: 2,
          compact: true,
        ),
        {
          'type': 21,
          'documentId': documentId,
          'sessionId': 'session-1',
          'snapshot': 'c25hcA==',
          'changes': ['YQ==', 'Yg=='],
          'seq': 12,
          'logLength': 2,
          'compact': true,
          'protocolVersion': 1,
        },
      );
      expect(decoded.sessionId, 'session-1');
      expect(decoded.snapshot, 'c25hcA==');
      expect(decoded.changes, ['YQ==', 'Yg==']);
      expect(decoded.seq, 12);
      expect(decoded.logLength, 2);
      expect(decoded.compact, isTrue);
      expect(decoded.protocolVersion, Protocol.protocolVersion);
    });

    test('push', () {
      final decoded = onTheWire(
        const RelayPushMessage(documentId: documentId, changes: ['YQ==']),
        {
          'type': 22,
          'documentId': documentId,
          'changes': ['YQ=='],
        },
      );
      expect(decoded.changes, ['YQ==']);
    });

    test('ack', () {
      final decoded = onTheWire(
        const RelayAckMessage(
          documentId: documentId,
          seq: 42,
          count: 3,
          logLength: 40,
          compact: false,
        ),
        {
          'type': 23,
          'documentId': documentId,
          'seq': 42,
          'count': 3,
          'logLength': 40,
          'compact': false,
        },
      );
      expect(decoded.seq, 42);
      expect(decoded.count, 3);
      expect(decoded.logLength, 40);
      expect(decoded.compact, isFalse);
    });

    test('changes', () {
      final decoded = onTheWire(
        const RelayChangesMessage(
          documentId: documentId,
          changes: ['YQ==', 'Yg=='],
          seq: 9,
          from: 'session-2',
        ),
        {
          'type': 24,
          'documentId': documentId,
          'changes': ['YQ==', 'Yg=='],
          'seq': 9,
          'from': 'session-2',
        },
      );
      expect(decoded.changes, ['YQ==', 'Yg==']);
      expect(decoded.seq, 9);
      expect(decoded.from, 'session-2');
    });

    test('snapshot upload', () {
      final decoded = onTheWire(
        const RelaySnapshotUploadMessage(
          documentId: documentId,
          snapshot: 'c25hcA==',
          upToSeq: 200,
        ),
        {
          'type': 25,
          'documentId': documentId,
          'snapshot': 'c25hcA==',
          'upToSeq': 200,
        },
      );
      expect(decoded.snapshot, 'c25hcA==');
      expect(decoded.upToSeq, 200);
    });

    test('state request', () {
      onTheWire(
        const RelayStateRequestMessage(documentId: documentId),
        {'type': 26, 'documentId': documentId},
      );
    });

    test('push preserves crdt_lf change bytes exactly', () {
      final document = CRDTDocument(peerId: PeerId.generate());
      final handler = CRDTFugueTextHandler(document, 'content')
        ..insert(0, 'hello');
      expect(handler.value, 'hello');

      final blobs = document
          .exportChanges()
          .map((change) => base64Encode(change.toBytes()))
          .toList();
      final decoded = roundTrip(
        RelayPushMessage(documentId: documentId, changes: blobs),
      );

      final replica = CRDTDocument(peerId: PeerId.generate());
      final replicaHandler = CRDTFugueTextHandler(replica, 'content');
      replica.importChanges(
        decoded.changes
            .map((blob) => Change.fromBytes(base64Decode(blob)))
            .toList(),
      );
      expect(replicaHandler.value, 'hello');
    });

    test('fromJson returns null outside the relay range', () {
      Map<String, dynamic> frame(int type) => {
            'type': type,
            'documentId': documentId,
          };

      for (final type in [0, 8, 19, 27, 39, 100, 102]) {
        expect(RelayMessage.fromJson(frame(type)), isNull);
      }
    });

    test('relay type codes do not collide with core or plugin codes', () {
      final coreCodes = {
        ...MessageType.values.map((type) => type.value),
        ...CentralMessageType.values.map((type) => type.value),
      };
      final relayCodes =
          RelayMessageType.values.map((type) => type.value).toSet();

      expect(coreCodes.intersection(relayCodes), isEmpty);
      expect(relayCodes.every((code) => code >= 20 && code <= 39), isTrue);
      // Plugin codes start at 100.
      expect(relayCodes.every((code) => code < 100), isTrue);
    });
  });
}
