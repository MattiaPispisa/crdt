// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/central/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/plugin/common.dart';
import 'package:crdt_lf_sync/src/relay/common/common.dart';
import 'package:test/test.dart';

void main() {
  group('RelayMessage', () {
    const documentId = 'room-1';

    /// Encodes with [Message.toJson] and decodes with [RelayMessage.fromJson],
    /// asserting the round-tripped JSON is identical.
    T roundTrip<T extends Message>(T message) {
      final json =
          jsonDecode(jsonEncode(message.toJson())) as Map<String, dynamic>;
      final decoded = RelayMessage.fromJson(json);
      expect(decoded, isNotNull);
      expect(decoded, isA<T>());
      expect(decoded!.toJson(), message.toJson());
      return decoded as T;
    }

    test('hello round-trips', () {
      final author = PeerId.generate();
      final decoded = roundTrip(
        RelayHelloMessage(documentId: documentId, author: author),
      );
      expect(decoded.author, author);
      expect(decoded.protocolVersion, Protocol.protocolVersion);
    });

    test('hello and welcome from a build without the version still decode', () {
      // Backward compatibility: a 0.8.x peer sends no protocolVersion. It
      // reads as 1, the version those frames actually speak.
      //
      // The literal below is on purpose: it must not follow
      // Protocol.protocolVersion when that moves on, or an old peer would be
      // read as current and accepted.
      final author = PeerId.generate();

      final hello = RelayHelloMessage.fromJson({
        'type': RelayMessageType.relayHello.value,
        'documentId': documentId,
        'author': author.toString(),
      });
      expect(hello.protocolVersion, 1);
      expect(Protocol.firstProtocolVersion, 1);

      final welcome = RelayWelcomeMessage.fromJson({
        'type': RelayMessageType.relayWelcome.value,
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

    test('hello and welcome carry acceptsFragments only when true', () {
      final author = PeerId.generate();
      for (final accepts in [true, false]) {
        final hello = roundTrip(
          RelayHelloMessage(
            documentId: documentId,
            author: author,
            acceptsFragments: accepts,
          ),
        );
        final welcome = roundTrip(
          RelayWelcomeMessage(
            documentId: documentId,
            sessionId: 'session-1',
            changes: const [],
            seq: 0,
            logLength: 0,
            compact: false,
            acceptsFragments: accepts,
          ),
        );

        expect(hello.acceptsFragments, accepts);
        expect(welcome.acceptsFragments, accepts);
        expect(hello.toJson().containsKey('acceptsFragments'), accepts);
        expect(welcome.toJson().containsKey('acceptsFragments'), accepts);
      }
    });

    test('welcome round-trips', () {
      final decoded = roundTrip(
        const RelayWelcomeMessage(
          documentId: documentId,
          sessionId: 'session-1',
          snapshot: 'c25hcA==',
          changes: ['YQ==', 'Yg=='],
          seq: 12,
          logLength: 2,
          compact: true,
        ),
      );
      expect(decoded.sessionId, 'session-1');
      expect(decoded.snapshot, 'c25hcA==');
      expect(decoded.changes, ['YQ==', 'Yg==']);
      expect(decoded.seq, 12);
      expect(decoded.logLength, 2);
      expect(decoded.compact, isTrue);
      expect(decoded.protocolVersion, Protocol.protocolVersion);
    });

    test('welcome round-trips without snapshot', () {
      final decoded = roundTrip(
        const RelayWelcomeMessage(
          documentId: documentId,
          sessionId: 'session-1',
          changes: [],
          seq: 0,
          logLength: 0,
          compact: false,
        ),
      );
      expect(decoded.snapshot, isNull);
      expect(decoded.changes, isEmpty);
    });

    test('push round-trips', () {
      final decoded = roundTrip(
        const RelayPushMessage(documentId: documentId, changes: ['YQ==']),
      );
      expect(decoded.changes, ['YQ==']);
    });

    test('ack round-trips', () {
      final decoded = roundTrip(
        const RelayAckMessage(
          documentId: documentId,
          seq: 42,
          count: 3,
          logLength: 42,
          compact: false,
        ),
      );
      expect(decoded.seq, 42);
      expect(decoded.count, 3);
    });

    test('changes round-trips', () {
      final decoded = roundTrip(
        const RelayChangesMessage(
          documentId: documentId,
          changes: ['YQ==', 'Yg=='],
          seq: 9,
          from: 'session-2',
        ),
      );
      expect(decoded.changes, hasLength(2));
      expect(decoded.seq, 9);
      expect(decoded.from, 'session-2');
    });

    test('snapshot upload round-trips', () {
      final decoded = roundTrip(
        const RelaySnapshotUploadMessage(
          documentId: documentId,
          snapshot: 'c25hcA==',
          upToSeq: 200,
        ),
      );
      expect(decoded.snapshot, 'c25hcA==');
      expect(decoded.upToSeq, 200);
    });

    test('state request round-trips', () {
      roundTrip(const RelayStateRequestMessage(documentId: documentId));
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

    test('getTypeOrNull reads the type of an encoded relay frame', () {
      final codec = JsonMessageCodec<Message>(
        toJson: (message) => message.toJson(),
        fromJson: (json) =>
            RelayMessage.fromJson(json) ?? Message.fromJson(json),
      );

      final data = codec.encode(
        const RelayStateRequestMessage(documentId: documentId),
      );
      expect(
        Message.getTypeOrNull(data!),
        RelayMessageType.relayStateRequest.value,
      );
    });

    test('a plugin-aware codec decodes relay and core frames', () {
      final codec = PluginAwareMessageCodec.fromPlugins(
        plugins: const [],
        defaultCodec: JsonMessageCodec<Message>(
          toJson: (message) => message.toJson(),
          fromJson: (json) =>
              RelayMessage.fromJson(json) ?? Message.fromJson(json),
        ),
      );

      final relayFrame = codec.encode(
        const RelayPushMessage(documentId: documentId, changes: ['YQ==']),
      );
      expect(codec.decode(relayFrame!), isA<RelayPushMessage>());

      final coreFrame = codec.encode(
        Message.ping(documentId: documentId, timestamp: 7),
      );
      expect(codec.decode(coreFrame!), isA<PingMessage>());
    });
  });
}
