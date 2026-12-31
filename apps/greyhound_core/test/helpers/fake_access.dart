// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/plugins.dart';
import 'package:en_logger/en_logger.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:persistence_conformance/persistence_conformance.dart';

import 'fake_sync_client.dart';
import 'test_config.dart';

/// The password [FakeAccess] proposes.
const kProposedPassword = 'proposed-password';

/// An access whose server lets in the clients with [roomPassword].
class FakeAccess extends RoomAccess {
  FakeAccess({this.roomPassword, Map<String, String> saved = const {}})
    : saved = {...saved},
      clients = [],
      derived = [];

  /// The password in use in every room; `null` lets everyone in.
  String? roomPassword;

  /// The saved passwords, by room.
  final Map<String, String> saved;

  /// Every client created, the last one still in the room.
  final List<FakePeerClient> clients;

  /// The passwords a key was created from.
  final List<String> derived;

  /// While set, [createKey] waits for it.
  Completer<void>? deriving;

  /// While set, [savedKey], [createKey] and [saveKey] throw it.
  Error? readError;
  Error? createError;
  Error? saveError;

  /// While set, every client created reports it as soon as it connects.
  SyncFault? connectFault;

  @override
  int get minPasswordLength => 8;

  @override
  String proposePassword() => kProposedPassword;

  @override
  String? parsePassword(String typed) {
    final password = typed.trim();
    return password.length < minPasswordLength ? null : password;
  }

  RoomKey _key(String password) =>
      RoomKey(password: password, token: 'token of $password');

  @override
  Future<RoomKey> createKey(String roomId, String password) async {
    derived.add(password);
    await deriving?.future;
    _throwIfSet(createError);
    return _key(password);
  }

  @override
  Future<RoomKey?> savedKey(String roomId) async {
    _throwIfSet(readError);
    final password = saved[roomId];
    return password == null ? null : _key(password);
  }

  @override
  Future<void> saveKey(String roomId, RoomKey key) async {
    _throwIfSet(saveError);
    saved[roomId] = key.password;
  }

  void _throwIfSet(Error? error) {
    if (error != null) {
      throw error;
    }
  }

  @override
  String inviteTo(String roomId, String password) =>
      'https://example.com/#/room/$roomId'
      '?key=${Uri.encodeComponent(password)}';

  @override
  RoomInvite? readInvite(Uri address) {
    final place = address.hasFragment ? Uri.parse(address.fragment) : address;
    final segments = place.pathSegments;
    if (segments.length < 2 || segments.first != 'room') {
      return null;
    }
    final roomId = parseRoomId(segments[1]);
    return roomId == null
        ? null
        : RoomInvite(
            roomId: roomId,
            password: parsePassword(place.queryParameters['key'] ?? ''),
          );
  }

  @override
  CRDTSyncClient createClient(
    CRDTDocument document,
    List<ClientSyncPlugin> plugins,
    RoomKey key,
  ) {
    final client = FakePeerClient(
      document: document,
      plugins: plugins,
      token: key.token,
      refused: roomPassword != null && key.password != roomPassword,
    )..connectFault = connectFault;
    clients.add(client);
    return client;
  }

  @override
  RoomRefusal? refusalOf(CRDTSyncClient client) =>
      (client as FakePeerClient).refusal;
}

/// A client a test moves by hand. [connect] joins at once, or is [refused].
class FakePeerClient extends FakeSyncClient {
  FakePeerClient({
    required super.document,
    required super.plugins,
    required this.token,
    required this.refused,
  }) : _status = StreamController.broadcast();

  final String token;
  final bool refused;
  final StreamController<ConnectionStatus> _status;

  RoomRefusal? refusal;

  /// What [connect] reports on [faults] before it does anything else.
  SyncFault? connectFault;
  bool disposed = false;

  @override
  ConnectionStatus connectionStatusValue = ConnectionStatus.disconnected;

  @override
  Stream<ConnectionStatus> get connectionStatus => _status.stream;

  void move(ConnectionStatus status, {RoomRefusalReason? refusal}) {
    if (refusal != null) {
      this.refusal = RoomRefusal(refusal, source: Object());
    }
    connectionStatusValue = status;
    _status.add(status);
  }

  @override
  Future<bool> connect() async {
    final fault = connectFault;
    if (fault != null) {
      reportSyncFault(fault);
    }
    refused
        ? move(ConnectionStatus.error, refusal: RoomRefusalReason.password)
        : move(ConnectionStatus.connected);
    return !refused;
  }

  @override
  void dispose() => disposed = true;
}

/// An in-memory storage that records when it opens and when it closes.
class RecordingBackend extends InMemoryStorageBackend {
  RecordingBackend({required this.events, required this.shared});

  final List<String> events;
  final InMemoryStorageBackend shared;

  /// While set, [close] waits for it.
  static Completer<void>? closing;

  @override
  InMemoryDocumentStorage storageForDocument(String documentId) =>
      shared.storageForDocument(documentId);

  @override
  InMemoryPeerIdStorage peerIdStorageForDocument(String documentId) =>
      shared.peerIdStorageForDocument(documentId);

  @override
  Set<String> get documentIds => shared.documentIds;

  @override
  void deleteDocument(String documentId) {
    events.add('delete');
    shared.deleteDocument(documentId);
  }

  @override
  Future<void> close() async {
    await closing?.future;
    events.add('close');
  }
}

/// Registers, until the end of the current test, a configuration with
/// [access], and returns the openings and closings of its storage.
///
/// A deleted room loses its password in [access]. [createClient] replaces the
/// one of [testConfig] when there is no [access]. With a
/// [storageError] the storage does not open.
Future<List<String>> useAccess(
  RoomAccess? access, {
  CRDTSyncClient Function(CRDTDocument, List<ClientSyncPlugin>)? createClient,
  Error? storageError,
}) async {
  final events = <String>[];
  final shared = InMemoryStorageBackend();

  Future<void> register(GreyhoundConfig config) async {
    await getIt.unregister<GreyhoundConfig>();
    getIt.registerSingleton<GreyhoundConfig>(config);
  }

  await register(
    GreyhoundConfig(
      appName: testConfig.appName,
      logoAsset: testConfig.logoAsset,
      themeSeed: testConfig.themeSeed,
      sourceUrl: testConfig.sourceUrl,
      exportPrefix: testConfig.exportPrefix,
      exportLinkColor: testConfig.exportLinkColor,
      exportDarkLinkColor: testConfig.exportDarkLinkColor,
      tagline: testConfig.tagline,
      about: testConfig.about,
      welcomeIntro: testConfig.welcomeIntro,
      deleteRoomNotice: testConfig.deleteRoomNotice,
      settingsKey: testConfig.settingsKey,
      openRoomStorage: () async {
        if (storageError != null) {
          throw storageError;
        }
        events.add('open');
        return RecordingBackend(events: events, shared: shared);
      },
      createClient: access == null
          ? createClient ?? testConfig.createClient
          : null,
      access: access,
      onRoomDeleted: (roomId) async {
        if (access is FakeAccess) {
          access.saved.remove(roomId);
        }
      },
      serverDescription: testConfig.serverDescription,
    ),
  );
  addTearDown(() {
    RecordingBackend.closing = null;
    return register(testConfig);
  });
  return events;
}

/// The messages the app logs from now on, whatever the scope. Let some real
/// time pass before reading them. [entries] receives the whole logs.
///
/// The loggers are new: a log waits for the one before it, and that one can be
/// stuck in the fake clock of a test that ended.
Future<List<String>> recordLogs({List<EnLoggerEntry>? entries}) async {
  final messages = <String>[];
  final logger = createAppLogger()
    ..addHandler(_RecordingHandler(messages, entries ?? []));
  await getIt.unregister<EnLogger>();
  getIt.registerSingleton<EnLogger>(logger);
  for (final scope in LogScope.values) {
    await getIt.unregister<EnLogger>(instanceName: scope.name);
    getIt.registerSingleton<EnLogger>(
      logger.getConfiguredInstance(prefix: scope.prefix),
      instanceName: scope.name,
    );
  }
  return messages;
}

/// The errors in [entries]: message, room in the tags, and error.
List<(String, Object?, Object?)> loggedErrors(List<EnLoggerEntry> entries) => [
  for (final entry in entries)
    if (entry.severity == Severity.error)
      (entry.message, entry.tags['room'], entry.error),
];

/// Keeps the messages of the error reports it is asked to send.
class RecordingReportHandler extends EnLoggerHandler {
  /// Has nothing at first.
  RecordingReportHandler() : super(handlerId: errorReportHandlerId);

  final List<String> reports = [];

  @override
  bool can({required Severity severity, String? prefix}) =>
      severity.atLeastError;

  @override
  void write(EnLoggerEntry entry) => reports.add(entry.message);
}

class _RecordingHandler extends EnLoggerHandler {
  _RecordingHandler(this.messages, this.entries);

  final List<String> messages;
  final List<EnLoggerEntry> entries;

  @override
  void write(EnLoggerEntry entry) {
    messages.add('${entry.message} ${entry.error ?? ''}');
    entries.add(entry);
  }
}

/// Lets a room close and open: frames, with real time between them.
///
/// Closing a storage waits for futures that the fake clock of a test never
/// completes.
Future<void> settleRoom(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}

/// A widget test that leaves its room at the end, so nothing stays pending.
void testRoom(
  String description,
  Future<void> Function(WidgetTester tester) body,
) {
  testWidgets(description, (tester) async {
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    await settleRoom(tester);
  });
}
