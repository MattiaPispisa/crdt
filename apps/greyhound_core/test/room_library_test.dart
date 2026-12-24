// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/src/di/service_locator.dart';
import 'package:greyhound_core/src/greyhound_config.dart';
import 'package:greyhound_core/src/services/room/room_library.dart';
import 'package:hive/hive.dart';

import 'helpers/fake_rooms.dart';
import 'helpers/test_config.dart';

void main() {
  group('RoomLibrary', () {
    test('deletes a document from the storage of the app', () async {
      final folder = Directory.systemTemp.createTempSync('greyhound_rooms');
      addTearDown(() => folder.deleteSync(recursive: true));
      Hive.init(folder.path);
      CRDTHive.initialize();
      addTearDown(CRDTHive.closeAllBoxes);
      await useOtherConfig(onDisk: true);
      final writer = await getIt<GreyhoundConfig>().openRoomStorage();
      final room = await writer.openDocument('abc123');
      CRDTFugueTextHandler(room.document, 'content').insert(0, 'hello');
      await room.persistence.dispose();
      room.document.dispose();
      await room.persistence.storage.close();
      await writer.close();
      final library = RoomLibrary();

      await library.loadStoredRooms();
      expect(library.storedRoomIds, {'abc123'});

      expect(await library.delete('abc123', forget: () {}), isTrue);

      expect(library.storedRoomIds, isEmpty);
      final reader = await getIt<GreyhoundConfig>().openRoomStorage();
      expect(await reader.documentIds, isEmpty);
      await reader.close();
    });

    test('closes the storage after the last pending deletion', () async {
      final storage = await useFakeRooms(['first', 'second']);
      final first = storage.block('first');
      final second = storage.block('second');
      final library = getIt<RoomLibrary>();

      final deletions = [
        library.delete('first', forget: () {}),
        library.delete('second', forget: () {}),
      ];
      expect(library.isDeleting('first'), isTrue);

      first.complete();
      await deletions.first;
      expect(storage.closes, 0);
      expect(library.isDeleting('first'), isFalse);

      second.complete();
      await deletions.last;
      expect(storage.closes, 1);
    });

    test('deletes a room once however often it is asked', () async {
      final storage = await useFakeRooms(['abc123']);
      final library = getIt<RoomLibrary>();

      await Future.wait([
        library.delete('abc123', forget: () {}),
        library.delete('abc123', forget: () {}),
      ]);

      expect(storage.hooked, ['abc123']);
    });

    test('waits for a room that is still closing', () async {
      final storage = await useFakeRooms(['abc123']);
      final library = getIt<RoomLibrary>();
      final closing = Completer<void>();
      library.trackClosing('abc123', closing.future);

      final deleted = library.delete('abc123', forget: () {});
      await pumpEventQueue();
      expect(storage.ids, {'abc123'});

      closing.complete();
      await deleted;
      expect(storage.ids, isEmpty);
    });
  });
}
