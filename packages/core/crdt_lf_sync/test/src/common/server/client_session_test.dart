// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf_sync/session_host.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:fake_async/fake_async.dart';
import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';
import 'package:test/test.dart';

import '../../utils/fake_connection.dart';
import '../../utils/original_fault.dart';
import '../../utils/plugin_message.dart';
import '../../utils/scripted_connector.dart';
import '../../utils/server_plugin.dart';

/// Registers the document of each message, then runs [onTyped].
class _TestSession extends ClientSession {
  _TestSession({
    required super.connection,
    super.plugins,
    super.compressor,
    super.maxBufferSize,
    this.notifiesPlugins = true,
    this.onTyped,
    this.onUndecodable,
  })  : handled = [],
        super.base(id: 'session-1');

  /// Every message [handleTypedMessage] got, in order.
  final List<Message> handled;

  final bool notifiesPlugins;
  final void Function()? onTyped;
  final void Function()? onUndecodable;

  @override
  Future<void> handleTypedMessage(Message message) async {
    handled.add(message);
    registerDocument(message.documentId, notifyPlugins: notifiesPlugins);
    onTyped?.call();
  }

  @override
  void handleUndecodable(List<int> data) {
    onUndecodable?.call();
    super.handleUndecodable(data);
  }
}

/// An unhandled error in the zone fails each of these tests.
void main() {
  group('ClientSession faults', () {
    const corrupted = [0xff, 0xfe, 0x00, 0x01];
    final ping = utf8.encode(
      jsonEncode(Message.ping(documentId: 'doc', timestamp: 0).toJson()),
    );

    late OriginalFault fault;
    late FakeTransportConnection connection;
    late List<SessionEventGeneric> events;

    setUp(() {
      fault = OriginalFault();
      connection = FakeTransportConnection();
      events = [];
    });

    List<SessionEventGeneric> errors() =>
        events.where((e) => e.type == SessionEventType.error).toList();

    _TestSession open({
      List<ServerSyncPlugin> plugins = const [],
      Compressor? compressor,
      int maxBufferSize = Protocol.maxBufferSize,
      bool notifiesPlugins = true,
      void Function()? onTyped,
      void Function()? onUndecodable,
    }) {
      final session = _TestSession(
        connection: connection,
        plugins: plugins,
        compressor: compressor,
        maxBufferSize: maxBufferSize,
        notifiesPlugins: notifiesPlugins,
        onTyped: onTyped,
        onUndecodable: onUndecodable,
      );
      addTearDown(session.dispose);
      session.events
          .where((event) => event is SessionEventGeneric)
          .cast<SessionEventGeneric>()
          .listen(events.add);
      return session;
    }

    test('a failed send carries its cause', () async {
      final session = open();
      connection.sendFault = fault;

      await expectLater(
        session.sendMessage(Message.ping(documentId: 'doc', timestamp: 0)),
        throwsA(same(fault.error)),
      );
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
      expect(errors().single.message, startsWith('Failed to send message'));
    });

    test('closes the session when the outbound buffer overflows', () async {
      connection.gate = Completer<void>();
      // Any real encoded message exceeds a 1-byte bound.
      final session = open(maxBufferSize: 1);

      await expectLater(
        session.sendMessage(Message.ping(documentId: 'doc', timestamp: 0)),
        throwsA(isA<OutboundBufferOverflow>()),
      );
      await pumpEventQueue();

      expect(
        events.where((e) => e.type == SessionEventType.disconnected),
        hasLength(1),
      );
    });

    test('sending on a closed session emits an error and does not throw',
        () async {
      final session = open();
      await session.close();

      await session.sendMessage(Message.ping(documentId: 'doc', timestamp: 0));
      await pumpEventQueue();

      expect(errors().single.message, contains('closed'));
    });

    test('what arrives while the connection closes is ignored', () async {
      final plugin = TestServerPlugin('plugin');
      final session = open(plugins: [plugin]);
      final gate = connection.firstCloseGate = Completer<void>();
      final closing = session.close();

      connection
        ..receive(ping)
        ..receiveError(fault.error, fault.stackTrace);
      await pumpEventQueue();

      expect(events.single.type, SessionEventType.disconnected);
      expect(session.handled, isEmpty);
      expect(plugin.calls, ['onNewSession', 'onSessionClosed']);

      gate.complete();
      await closing;
    });

    test('a close drops the messages that wait', () async {
      final gate = connection.gate = Completer<void>();
      final session = open();
      final sending = [
        for (var i = 0; i < 2; i++)
          session.sendMessage(Message.ping(documentId: 'doc', timestamp: i)),
      ];
      await pumpEventQueue();

      await session.close();
      gate.complete();
      await Future.wait(sending);

      expect(connection.sent, hasLength(1));
    });

    test('a dispose closes the connection, and leaves no timer', () {
      fakeAsync((async) {
        final session = open();
        var ended = false;
        session.events.listen((_) {}, onDone: () => ended = true);

        session.dispose();
        async.flushMicrotasks();

        expect(events.single.type, SessionEventType.disconnected);
        expect(events.single.message, 'Session disposed');
        expect(connection.isClosed, isTrue);
        expect(ended, isTrue);
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('a broken connection carries its cause, and is closed', () async {
      open();

      connection.receiveError(fault.error, fault.stackTrace);
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
      expect(connection.isClosed, isTrue);
    });

    test('a message handler that throws carries its cause', () async {
      open(onTyped: fault.raise);

      connection.receive(ping);
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
    });

    test('a corrupted frame is one event, with its cause', () async {
      open();

      connection.receive(corrupted);
      await pumpEventQueue();

      final error = errors().single;
      expect(error.message, startsWith('Failed to decode message: Format'));
      expect(error.error, isA<FormatException>());
      expect(error.stackTrace, isNotNull);
      expect(error.data, {'stackTrace': error.stackTrace});
      expect(connection.sent, hasLength(1));
    });

    test('names no document in an error about a frame it could not read',
        () async {
      final session = open();
      connection.receive(ping);
      await pumpEventQueue();
      expect(session.isSubscribedTo('doc'), isTrue);

      connection.receive(corrupted);
      await pumpEventQueue();

      expect(
        wireCodec.decode(connection.sent.single),
        isA<ErrorMessage>().having((e) => e.documentId, 'documentId', isEmpty),
      );
    });

    test('a frame of an unknown plugin is reported by type and size', () async {
      open();
      final frame = utf8.encode(
        jsonEncode({'type': MessageTypeValue.firstPluginValue, 'text': 'x'}),
      );

      connection
        ..receive(corrupted)
        ..receive(frame);
      await pumpEventQueue();

      final error = errors().last;
      expect(
        error.message,
        'Failed to decode message: type 100, ${frame.length} bytes. '
        'This message is not supported by any plugin.',
      );
      expect(error.error, isNull);
      expect(connection.sent, hasLength(1));
    });

    test('a frame of an unknown protocol type is reported by type and size',
        () async {
      open();
      // Reads as JSON, for a type no codec knows.
      final frame = utf8.encode(jsonEncode({'type': 19}));

      connection.receive(frame);
      await pumpEventQueue();

      expect(
        errors().single.message,
        'Failed to decode message: type 19, ${frame.length} bytes. '
        'This message is not supported by any plugin.',
      );
    });

    test('an unsupported outgoing message is reported by its type', () async {
      final session = open(plugins: [TestServerPlugin('other')]);

      await session.sendMessage(const PluginMessage(documentId: 'doc'));
      await pumpEventQueue();

      expect(
        errors().single.message,
        'Failed to encode message: type 100. '
        'This message is not supported by any plugin.',
      );
    });

    test('a corrupted frame on a connection that cannot send', () async {
      open();
      connection
        ..sendFault = fault
        ..receive(corrupted);
      await pumpEventQueue();

      expect(errors().first.error, isA<FormatException>());
      expect(errors().last, fault.isCarried);
      expect(connection.isClosed, isTrue);
    });

    test('a handleUndecodable that throws is an event', () async {
      open(onUndecodable: fault.raise);

      connection.receive(corrupted);
      await pumpEventQueue();

      expect(errors(), hasLength(2));
      expect(errors().last, fault.isCarried);
    });

    test('answers a fragment out of order, and stays open', () async {
      open();
      final fragments =
          FrameFragmenter(maxFrameSize: 1024).split(List.filled(3000, 0));

      connection.receive(fragments.elementAt(1));
      await pumpEventQueue();

      final error = wireCodec.decode(connection.sent.single)! as ErrorMessage;
      expect(error.code, Protocol.errorInvalidMessage);
      expect(error.message, contains('out of order'));
      expect(connection.isConnected, isTrue);
    });

    test('a fragment out of order carries its cause, also with no answer',
        () async {
      open();
      final fragments =
          FrameFragmenter(maxFrameSize: 1024).split(List.filled(3000, 0));

      connection
        ..sendFault = fault
        ..receive(fragments.elementAt(1));
      await pumpEventQueue();

      expect(errors().first.error, isA<FragmentReassemblyException>());
      expect(errors().first.stackTrace, isNotNull);
      expect(errors().last, fault.isCarried);
    });

    test('a silent client is reported with a TimeoutException', () {
      fakeAsync((async) {
        open();

        async.elapse(Protocol.clientTimeout * 2);

        expect(errors().single.message, startsWith('Client timeout'));
        expect(
          errors().single.error,
          isA<TimeoutException>().having(
            (e) => e.message,
            'message',
            startsWith('[ClientSession]'),
          ),
        );
        expect(errors().single.stackTrace, isNotNull);
      });
    });

    test('a client that keeps sending is not timed out', () {
      fakeAsync((async) {
        connection = FakeTransportConnection(sync: true);
        open();

        for (var i = 0; i < 6; i++) {
          async.elapse(Protocol.clientTimeout ~/ 2);
          connection.receive(ping);
        }

        expect(events, isEmpty);
        expect(connection.isConnected, isTrue);
      });
    });

    group('with a compressor that is not the identity', () {
      const compressor = ReversingCompressor();

      test('joins the fragments of a compressed frame', () async {
        final session = open(compressor: compressor);
        final frame = wireCodec.encode(
          Message.ping(documentId: 'd' * 3000, timestamp: 7),
        )!;

        FrameFragmenter(maxFrameSize: 1024)
            .split(compressor.compress(frame))
            .forEach(connection.receive);
        await pumpEventQueue();

        expect(
          session.handled.single,
          isA<PingMessage>().having((ping) => ping.timestamp, 'timestamp', 7),
        );
      });

      test('stays quiet about a plugin frame it cannot read', () async {
        open(compressor: compressor);

        connection.receive(
          compressor.compress(
            utf8.encode(
              jsonEncode({'type': MessageTypeValue.firstPluginValue}),
            ),
          ),
        );
        await pumpEventQueue();

        expect(errors().single.message, contains('type 100,'));
        expect(connection.sent, isEmpty);
      });
    });

    group('of a plugin', () {
      test('that is not told about a document', () async {
        final plugin = TestServerPlugin('plugin');
        final session = open(plugins: [plugin], notifiesPlugins: false);

        connection.receive(ping);
        await pumpEventQueue();

        expect(session.isSubscribedTo('doc'), isTrue);
        expect(plugin.calls, ['onNewSession', 'onMessage']);
      });

      for (final hook in [
        'onNewSession',
        'onMessage',
        'onDocumentRegistered',
        'onSessionClosed',
      ]) {
        test('that throws in $hook stops nothing else', () async {
          final broken =
              TestServerPlugin('broken', failsIn: hook, fault: fault);
          final healthy = TestServerPlugin('healthy');
          var handled = 0;
          final session = open(
            plugins: [broken, healthy],
            onTyped: () => handled++,
          );

          connection.receive(ping);
          await pumpEventQueue();
          await session.close();
          await pumpEventQueue();

          expect(errors().single, fault.isCarried);
          expect(errors().single.message, contains('broken'));
          expect(healthy.calls, [
            'onNewSession',
            'onMessage',
            'onDocumentRegistered',
            'onSessionClosed',
          ]);
          expect(handled, 1);
          expect(events.last.type, SessionEventType.disconnected);
          expect(connection.isClosed, isTrue);
        });
      }
    });
  });
}
