// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';

import 'package:crdt_lf_sync/session_host.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import '../../utils/fake_connection.dart';
import '../../utils/original_fault.dart';
import '../../utils/server_plugin.dart';

/// Registers the document of each message, then runs [onTyped].
class _TestSession extends ClientSession {
  _TestSession({
    required super.connection,
    super.plugins,
    this.onTyped,
    this.onUndecodable,
  }) : super.base(id: 'session-1');

  final void Function()? onTyped;
  final void Function()? onUndecodable;

  @override
  Future<void> handleTypedMessage(Message message) async {
    registerDocument(message.documentId);
    onTyped?.call();
  }

  @override
  void handleUndecodable(List<int> data) {
    onUndecodable?.call();
    super.handleUndecodable(data);
  }
}

/// A plugin message, for a build that has no such plugin.
class _PluginMessage extends Message {
  const _PluginMessage() : super(const _PluginType(), 'secret-document');

  @override
  Map<String, dynamic> toJson() => {'text': 'secret'};

  @override
  String toString() => 'secret';
}

class _PluginType implements MessageTypeValue {
  const _PluginType();

  @override
  int get value => MessageTypeValue.firstPluginValue;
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
      void Function()? onTyped,
      void Function()? onUndecodable,
    }) {
      final session = _TestSession(
        connection: connection,
        plugins: plugins,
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

    test('a broken connection carries its cause', () async {
      open();

      connection.receiveError(fault.error, fault.stackTrace);
      await pumpEventQueue();

      expect(errors().single, fault.isCarried);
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

      await session.sendMessage(const _PluginMessage());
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

    group('of a plugin', () {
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
