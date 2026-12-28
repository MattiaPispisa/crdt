// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/transporter.dart';
import 'package:test/test.dart';

import '../utils/fake_connection.dart';

class _FakeConnector implements TransportConnector {
  final List<FakeTransportConnection> opened = [];

  @override
  Future<TransportConnection> connect() async {
    final connection = FakeTransportConnection();
    opened.add(connection);
    return connection;
  }
}

void main() {
  group('Transport', () {
    test('reports the peer closing as an error on incoming', () async {
      final connector = _FakeConnector();
      final transport = Transport.create(connector);

      final errors = <Object>[];
      transport.incoming.listen((_) {}, onError: errors.add);

      await transport.send([1]);
      await connector.opened.single.peerCloses();
      await Future<void>.delayed(Duration.zero);

      expect(errors, hasLength(1));
    });

    test('a peer that closes is a TransportClosedException', () async {
      final connector = _FakeConnector();
      final transport = Transport.create(connector);
      final errors = <Object>[];
      transport.incoming.listen((_) {}, onError: errors.add);

      await transport.send([1]);
      await connector.opened.single.peerCloses();
      await Future<void>.delayed(Duration.zero);

      expect(
        errors.single,
        isA<TransportClosedException>()
            .having((e) => e.code, 'code', isNull)
            .having((e) => e.reason, 'reason', isNull),
      );
    });

    test('keeps the close the connection already explained', () async {
      final connector = _FakeConnector();
      final transport = Transport.create(connector);
      final errors = <Object>[];
      transport.incoming.listen((_) {}, onError: errors.add);
      const closed = TransportClosedException(code: 1008, reason: 'policy');

      await transport.send([1]);
      connector.opened.single.receiveError(closed);
      await connector.opened.single.peerCloses();
      await Future<void>.delayed(Duration.zero);

      expect(errors, [same(closed)]);
    });

    test('a TransportClosedException prints the code and the reason it has',
        () {
      expect(
        '${const TransportClosedException(code: 1008, reason: 'policy')}',
        allOf(contains('1008'), contains('policy')),
      );
      expect(
        '${const TransportClosedException()}',
        allOf(startsWith('TransportClosedException'), isNot(contains('null'))),
      );
    });

    test('refuses to send once the peer has closed', () async {
      // Without this a send opens a second socket behind the consumer's back:
      // a connection that never handshakes, on a client that looks healthy.
      final connector = _FakeConnector();
      final transport = Transport.create(connector);
      transport.incoming.listen((_) {}, onError: (_) {});

      await transport.send([1]);
      await connector.opened.single.peerCloses();
      await Future<void>.delayed(Duration.zero);

      await expectLater(transport.send([2]), throwsStateError);
      expect(connector.opened, hasLength(1));
    });

    test('opens one socket for a run of sends', () async {
      final connector = _FakeConnector();
      final transport = Transport.create(connector);
      addTearDown(transport.close);

      await transport.send([1]);
      await transport.send([2]);

      expect(connector.opened, hasLength(1));
      expect(connector.opened.single.sent, hasLength(2));
    });
  });
}
