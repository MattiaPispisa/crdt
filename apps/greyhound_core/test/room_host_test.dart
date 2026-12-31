// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_sync/peer.dart';
import 'package:crdt_lf_sync/signaling.dart';
import 'package:en_logger/en_logger.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:greyhound_core/src/services/room/room_session.dart';
import 'package:greyhound_core/src/widgets/room_builder.dart';

import 'helpers/fake_access.dart';
import 'helpers/memory_storage.dart';

const _key = RoomKey(password: 'first-one', token: 'token of first-one');

/// Pumps an open room and returns a reader of its session, `null` while it is
/// loading. [rooms] outlives the page, as in the app.
Future<RoomSession? Function()> _pumpRoom(
  WidgetTester tester, {
  RoomKey? roomKey = _key,
  RoomsCubit? rooms,
}) async {
  RoomSession? current;
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider.value(
          value: rooms ?? RoomsCubit(config: getIt(), storage: MemoryStorage()),
        ),
        BlocProvider(
          create: (_) =>
              UserSettingsCubit(config: getIt(), storage: MemoryStorage()),
        ),
      ],
      child: MaterialApp(
        home: RoomBuilder(
          roomId: 'abc123',
          roomKey: roomKey,
          loading: (_) {
            current = null;
            return const SizedBox();
          },
          builder: (_, room) {
            current = room;
            return const SizedBox();
          },
        ),
      ),
    ),
  );
  await settleRoom(tester);
  return () => current;
}

/// Goes to another app and comes back.
void _hideAndShow(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

ErrorMessage _refusal(String code) =>
    ErrorMessage(documentId: 'abc123', code: code, message: 'no');

void main() {
  group('RoomHost.reopen', () {
    testRoom('opens the storage only after the last close ended', (
      tester,
    ) async {
      final access = FakeAccess();
      final events = await useAccess(access);
      final room = await _pumpRoom(tester);
      final first = room()!;
      // Still waiting for the write delay when the room closes.
      first.text.insert(0, 'last words');

      final closing = RecordingBackend.closing = Completer<void>();
      unawaited(first.reopen());
      await settleRoom(tester);
      expect(events, ['open']);
      expect(room(), isNull);
      expect(access.clients.single.disposed, isTrue);

      closing.complete();
      await settleRoom(tester);
      expect(events, ['open', 'close', 'open']);
      expect(room()!.text.value, 'last words');
      expect(room()!.document, isNot(same(first.document)));
      expect(room()!.document.peerId, first.document.peerId);
    });

    testRoom('opens once for two quick taps', (tester) async {
      final events = await useAccess(FakeAccess());
      final room = await _pumpRoom(tester);

      final first = room()!;
      unawaited(first.reopen());
      unawaited(first.reopen());
      await settleRoom(tester);

      expect(events, ['open', 'close', 'open']);
    });

    testRoom('takes a password given while it is running', (tester) async {
      final access = FakeAccess();
      await useAccess(access);
      final room = await _pumpRoom(tester);

      final first = room()!;
      unawaited(first.reopen());
      unawaited(first.reopen(password: 'second-one'));
      await settleRoom(tester);

      expect(room()!.key!.password, 'second-one');
      expect(access.clients.last.token, 'token of second-one');
    });

    testRoom('does not open a room that left meanwhile', (tester) async {
      for (final waitsFor in ['close', 'key']) {
        final access = FakeAccess();
        final events = await useAccess(access);
        final room = await _pumpRoom(tester);
        final gate = Completer<void>();
        waitsFor == 'close'
            ? RecordingBackend.closing = gate
            : access.deriving = gate;

        unawaited(room()!.reopen(password: 'second-one'));
        await settleRoom(tester);
        await tester.pumpWidget(const SizedBox());
        gate.complete();
        await settleRoom(tester);

        expect(events, ['open', 'close'], reason: waitsFor);
        expect(access.clients, hasLength(1), reason: waitsFor);
      }
    });

    testRoom('lets a deletion wait for it', (tester) async {
      final access = FakeAccess(saved: {'abc123': 'first-one'});
      final events = await useAccess(access);
      final rooms = RoomsCubit(config: getIt(), storage: MemoryStorage());
      final room = await _pumpRoom(tester, rooms: rooms);
      final closing = RecordingBackend.closing = Completer<void>();

      unawaited(room()!.reopen());
      await settleRoom(tester);
      await tester.pumpWidget(const SizedBox());
      final deleted = rooms.delete('abc123');
      await settleRoom(tester);
      expect(events, ['open']);

      closing.complete();
      await settleRoom(tester);
      expect(await deleted, isTrue);
      expect(events, ['open', 'close', 'open', 'delete', 'close']);
      expect(access.saved, isEmpty);
    });

    testRoom('runs when the app comes back after a refused password only', (
      tester,
    ) async {
      final access = FakeAccess(roomPassword: 'another-one');
      await useAccess(access);
      final room = await _pumpRoom(tester);
      expect(room()!.refusal.value, RoomRefusalReason.password);

      access.roomPassword = null;
      _hideAndShow(tester);
      await settleRoom(tester);
      expect(access.clients, hasLength(2));
      expect(room()!.refusal.value, isNull);

      access.clients.last.move(
        ConnectionStatus.error,
        refusal: RoomRefusalReason.replaced,
      );
      await settleRoom(tester);
      _hideAndShow(tester);
      await settleRoom(tester);
      expect(access.clients, hasLength(2));
      expect(room()!.refusal.value, RoomRefusalReason.replaced);
    });
  });

  testRoom('leaving a room and coming back waits for its close', (
    tester,
  ) async {
    // Without a password too.
    final events = await useAccess(null);
    final rooms = RoomsCubit(config: getIt(), storage: MemoryStorage());
    await _pumpRoom(tester, roomKey: null, rooms: rooms);
    final closing = RecordingBackend.closing = Completer<void>();

    await tester.pumpWidget(const SizedBox());
    final room = await _pumpRoom(tester, roomKey: null, rooms: rooms);
    expect(events, ['open']);

    closing.complete();
    await settleRoom(tester);
    expect(events, ['open', 'close', 'open']);
    expect(room()!.key, isNull);
  });

  group('the saved key', () {
    testRoom('is replaced only once the new password opens the room', (
      tester,
    ) async {
      final access = FakeAccess(
        roomPassword: 'right-one',
        saved: {'abc123': 'first-one'},
      );
      await useAccess(access);
      final room = await _pumpRoom(tester);

      unawaited(room()!.reopen(password: 'wrong-one'));
      await settleRoom(tester);
      expect(room()!.refusal.value, RoomRefusalReason.password);
      expect(access.saved, {'abc123': 'first-one'});

      // Trying again keeps the password tried last.
      unawaited(room()!.reopen());
      await settleRoom(tester);
      expect(access.clients.last.token, 'token of wrong-one');

      unawaited(room()!.reopen(password: 'right-one'));
      await settleRoom(tester);
      expect(room()!.refusal.value, isNull);
      expect(access.saved, {'abc123': 'right-one'});
    });
  });

  testRoom('logs every fault of its client, with its cause', (tester) async {
    final fault = SyncFault(
      kind: SyncFaultKind.connection,
      reason: 'connect to the server',
      error: StateError('unreachable'),
      stackTrace: StackTrace.current,
    );

    // A client made by the access, and one made by the configuration.
    for (final protected in [true, false]) {
      late FakePeerClient client;
      if (protected) {
        await useAccess(FakeAccess()..connectFault = fault);
      } else {
        await useAccess(
          null,
          createClient: (document, plugins) => client = FakePeerClient(
            document: document,
            plugins: plugins,
            token: '',
            refused: false,
          )..connectFault = fault,
        );
      }
      final entries = <EnLoggerEntry>[];
      await recordLogs(entries: entries);
      await _pumpRoom(tester, roomKey: protected ? _key : null);
      if (!protected) {
        // Also one that comes while the room is closing.
        await tester.pumpWidget(const SizedBox());
        client.reportSyncFault(fault);
        await settleRoom(tester);
      }

      final logged = entries.where((e) => e.severity == Severity.warning);
      expect(logged, hasLength(protected ? 1 : 2), reason: '$protected');
      for (final entry in logged) {
        expect(
          entry.message,
          allOf(
            contains('abc123'),
            contains('connection'),
            contains('connect to the server'),
            contains('${fault.error}'),
          ),
        );
      }
      expect(loggedErrors(entries), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await settleRoom(tester);
    }
  });

  testRoom('logs an error with a fixed message', (tester) async {
    final storageError = StateError('storage');
    final createError = StateError('create');
    final fault = SyncFault(
      reason: 'apply the changes',
      error: StateError('fault'),
    );
    final access = FakeAccess()..connectFault = fault;
    await useAccess(access, storageError: storageError);
    final entries = <EnLoggerEntry>[];
    await recordLogs(entries: entries);
    final room = await _pumpRoom(tester);
    expect(tester.takeException(), same(storageError));

    access
      ..connectFault = null
      ..createError = createError;
    unawaited(room()!.reopen(password: 'second-one'));
    await settleRoom(tester);
    expect(tester.takeException(), same(storageError));

    expect(
      loggedErrors(entries),
      unorderedEquals([
        ('Room storage failed', 'abc123', storageError),
        ('Sync fault: data', 'abc123', fault.error),
        ('Cannot create the room key', 'abc123', createError),
        ('Room storage failed', 'abc123', storageError),
      ]),
    );
    expect(
      entries.singleWhere((e) => e.error == fault.error).tags['reason'],
      fault.reason,
    );
  });

  testRoom('logs only a normal refusal as a warning', (tester) async {
    for (final (error, severity) in [
      for (final code in [
        SignalingProtocol.errorJoinRefused,
        SignalingProtocol.errorRoomFull,
        SignalingProtocol.errorPeerReplaced,
      ])
        (_refusal(code), Severity.warning),
      (_refusal(PeerProtocol.errorPeerRefused), Severity.error),
      (StateError('no'), Severity.error),
    ]) {
      final fault = SyncFault(
        kind: SyncFaultKind.refusal,
        reason: 'join the room',
        error: error,
      );
      await useAccess(FakeAccess()..connectFault = fault);
      final entries = <EnLoggerEntry>[];
      await recordLogs(entries: entries);
      await _pumpRoom(tester);

      final logged = entries.where((e) => e.message.contains('refusal'));
      expect(logged.single.severity, severity, reason: '$error');
      await tester.pumpWidget(const SizedBox());
      await settleRoom(tester);
    }
  });

  group('a full room', () {
    testRoom('is told while the client tries again', (tester) async {
      final access = FakeAccess();
      await useAccess(access);
      final room = await _pumpRoom(tester);
      final client = access.clients.single..move(ConnectionStatus.reconnecting);
      await settleRoom(tester);
      expect(room()!.refusal.value, isNull);

      // The same status as before: no event tells the refusal.
      client.refusal = const RoomRefusal(
        RoomRefusalReason.full,
        source: 'first',
      );
      await tester.pump(const Duration(seconds: 1));
      expect(room()!.refusal.value, RoomRefusalReason.full);

      client.move(ConnectionStatus.connected);
      await settleRoom(tester);
      expect(room()!.refusal.value, isNull);

      // The network is lost: the client still holds the old refusal.
      client.move(ConnectionStatus.reconnecting);
      await settleRoom(tester);
      expect(room()!.refusal.value, isNull);

      client.move(
        ConnectionStatus.reconnecting,
        refusal: RoomRefusalReason.full,
      );
      await settleRoom(tester);
      expect(room()!.refusal.value, RoomRefusalReason.full);
    });
  });
}
