// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:greyhound_core/greyhound_core.dart';
import 'package:greyhound_core/src/services/room/room_library.dart';

import 'test_config.dart';

/// A storage holding only the ids of its documents.
class FakeBackend implements CRDTStorageBackend {
  FakeBackend([Iterable<String> stored = const []]) : ids = {...stored};

  /// The documents the storage holds.
  final Set<String> ids;

  /// While set for an id, its deletion waits for the completer.
  final Map<String, Completer<void>> blocked = {};

  /// Thrown by every deletion while set.
  Object? deleteError;

  /// How many times a backend was closed.
  int closes = 0;

  /// The rooms the app was told were deleted.
  final List<String> hooked = [];

  /// Keeps the deletion of [roomId] waiting until the completer completes.
  Completer<void> block(String roomId) => blocked[roomId] = Completer<void>();

  @override
  Future<Set<String>> get documentIds async => {...ids};

  @override
  Future<void> deleteDocument(String documentId) async {
    await blocked[documentId]?.future;
    final error = deleteError;
    if (error != null) {
      // Any object a storage throws.
      // ignore: only_throw_errors
      throw error;
    }
    ids.remove(documentId);
  }

  @override
  Future<void> close() async => closes++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Registers, until the end of the current test, a storage holding [stored]
/// and a fresh [RoomLibrary] over it.
Future<FakeBackend> useFakeRooms([Iterable<String> stored = const []]) async {
  final backend = FakeBackend(stored);
  Future<void> register(GreyhoundConfig config) async {
    await getIt.unregister<GreyhoundConfig>();
    getIt.registerSingleton<GreyhoundConfig>(config);
    await getIt.unregister<RoomLibrary>();
    getIt.registerSingleton<RoomLibrary>(RoomLibrary());
  }

  await register(
    GreyhoundConfig(
      appName: testConfig.appName,
      logoAsset: testConfig.logoAsset,
      themeSeed: testConfig.themeSeed,
      sourceUrl: testConfig.sourceUrl,
      exportPrefix: testConfig.exportPrefix,
      tagline: testConfig.tagline,
      welcomeIntro: testConfig.welcomeIntro,
      deleteRoomNotice: testConfig.deleteRoomNotice,
      settingsKey: testConfig.settingsKey,
      openRoomStorage: () async => backend,
      createClient: testConfig.createClient,
      onRoomDeleted: (roomId) async => backend.hooked.add(roomId),
      serverDescription: testConfig.serverDescription,
    ),
  );
  addTearDown(() => register(testConfig));
  return backend;
}
