// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:math';

import 'package:crdt_lf_sync/relay_server.dart';
import 'package:greyhound_markdown_server/greyhound_markdown_server.dart';
import 'package:test/test.dart';

import 'utils/fake_storage.dart';

const _room = 'room';

/// The limit of a snapshot chunk, written here on purpose.
const _chunk = 100000;

/// A snapshot whose chunks all differ.
final _longBlob = ['a' * _chunk, 'b' * _chunk, 'c'].join();

// Rooms as the TypeScript Worker left them.

Map<String, Object> _logOnly() => {
      'meta': {'seq': 3, 'snapChunks': 0},
      'log:0000000001': 'c1',
      'log:0000000002': 'c2',
      'log:0000000003': 'c3',
    };

Map<String, Object> _snapshotAndLog() => {
      'meta': {'seq': 12, 'snapChunks': 3},
      'snap:0': 'a' * _chunk,
      'snap:1': 'b' * _chunk,
      'snap:2': 'c',
      'log:0000000009': 'c9',
      'log:0000000010': 'c10',
      'log:0000000011': 'c11',
      'log:0000000012': 'c12',
    };

Map<String, Object> _snapshotOnly() => {
      'meta': {'seq': 12, 'snapChunks': 1},
      'snap:0': 'snap',
    };

/// Everything a store answers about [_room].
Future<Map<String, Object?>> _answers(RelayStore store) async {
  final snapshot = await store.getSnapshot(_room);
  List<Object> entries(List<RelayLogEntry> log) => [
        for (final entry in log) [entry.seq, entry.blob],
      ];
  return {
    'lastSeq': await store.lastSeq(_room),
    'logLength': await store.logLength(_room),
    'log': entries(await store.readLog(_room)),
    'logAfterSnapshot': entries(
      await store.readLog(_room, afterSeq: snapshot?.upToSeq ?? 0),
    ),
    'snapshot': snapshot == null ? null : [snapshot.upToSeq, snapshot.blob],
    'roomIds': await store.roomIds,
  };
}

void main() {
  late FakeStorage storage;
  late bool isRestoring;
  late RoomRelayStore store;

  void open([Map<String, Object> content = const {}]) {
    storage = FakeStorage(content);
    isRestoring = false;
    store = RoomRelayStore(
      storage,
      roomId: _room,
      isRestoring: () => isRestoring,
    );
  }

  Future<void> save(String blob, int upToSeq) => store.saveSnapshot(
        _room,
        RelaySnapshotRecord(blob: blob, upToSeq: upToSeq),
      );

  setUp(open);

  group('reads', () {
    test('an empty room', () async {
      expect(await _answers(store), {
        'lastSeq': 0,
        'logLength': 0,
        'log': isEmpty,
        'logAfterSnapshot': isEmpty,
        'snapshot': isNull,
        'roomIds': isEmpty,
      });
      expect(storage.content, isEmpty);
    });

    test('an old room with a log and no snapshot', () async {
      open(_logOnly());

      expect(await _answers(store), {
        'lastSeq': 3,
        'logLength': 3,
        'log': [
          [1, 'c1'],
          [2, 'c2'],
          [3, 'c3'],
        ],
        'logAfterSnapshot': hasLength(3),
        'snapshot': isNull,
        'roomIds': {_room},
      });
      expect(storage.content, _logOnly());
    });

    test('an old room with a snapshot in more chunks and a log', () async {
      open(_snapshotAndLog());

      expect(await _answers(store), {
        'lastSeq': 12,
        'logLength': 4,
        'log': [
          [9, 'c9'],
          [10, 'c10'],
          [11, 'c11'],
          [12, 'c12'],
        ],
        'logAfterSnapshot': hasLength(4),
        'snapshot': [8, _longBlob],
        'roomIds': {_room},
      });
    });

    test('an old room with a snapshot and an empty log', () async {
      open(_snapshotOnly());

      expect(await _answers(store), {
        'lastSeq': 12,
        'logLength': 0,
        'log': isEmpty,
        'logAfterSnapshot': isEmpty,
        'snapshot': [12, 'snap'],
        'roomIds': {_room},
      });
    });

    test('only the log entries after afterSeq', () async {
      open(_snapshotAndLog());

      final log = await store.readLog(_room, afterSeq: 10);

      expect(log.map((entry) => entry.seq), [11, 12]);
    });

    test('at most one log key, except for the log itself', () async {
      open(_snapshotAndLog());
      Future<int> logKeysRead(Future<void> Function() read) async {
        storage.readKeys.clear();
        await read();
        return storage.logKeysRead;
      }

      expect(await logKeysRead(() => store.lastSeq(_room)), 0);
      expect(await logKeysRead(() => store.roomIds), 0);
      expect(await logKeysRead(() => store.logLength(_room)), 1);
      expect(await logKeysRead(() => store.getSnapshot(_room)), 1);
      expect(await logKeysRead(() => store.readLog(_room)), 4);
      expect(await logKeysRead(() => store.append(_room, ['c13'])), 0);
      expect(await logKeysRead(() => save('new', 13)), 1);
    });
  });

  group('append', () {
    test('writes one padded key for each blob, and meta', () async {
      expect(await store.append(_room, ['c1', 'c2']), 2);
      expect(storage.content, {
        'log:0000000001': 'c1',
        'log:0000000002': 'c2',
        'meta': {'seq': 2, 'snapChunks': 0},
      });

      expect(await store.append(_room, ['c3']), 3);
      expect(storage.content, _logOnly());
    });

    test('goes on after an old snapshot, and keeps its chunks', () async {
      open(_snapshotOnly());

      expect(await store.append(_room, ['c13']), 13);

      expect(storage.content, {
        'log:0000000013': 'c13',
        'meta': {'seq': 13, 'snapChunks': 1},
        'snap:0': 'snap',
      });
      expect((await store.getSnapshot(_room))!.upToSeq, 12);
    });

    test('without blobs writes nothing', () async {
      expect(await store.append(_room, []), 0);

      expect(storage.content, isEmpty);
    });
  });

  group('saveSnapshot', () {
    test('writes the chunks and deletes the covered log', () async {
      open(_logOnly());

      await save(_longBlob, 2);

      expect(storage.content, {
        'log:0000000003': 'c3',
        'meta': {'seq': 3, 'snapChunks': 3},
        'snap:0': 'a' * _chunk,
        'snap:1': 'b' * _chunk,
        'snap:2': 'c',
      });
    });

    test('has no empty chunk after a full one', () async {
      open(_logOnly());

      await save('a' * _chunk, 3);

      expect(storage.content, {
        'meta': {'seq': 3, 'snapChunks': 1},
        'snap:0': 'a' * _chunk,
      });
    });

    test('deletes the extra chunks of the old snapshot', () async {
      open(_snapshotAndLog());

      await save('short', 12);

      expect(storage.content, {
        'meta': {'seq': 12, 'snapChunks': 1},
        'snap:0': 'short',
      });
    });

    test('keeps an empty blob', () async {
      open(_logOnly());

      await save('', 3);

      expect(storage.content, {
        'meta': {'seq': 3, 'snapChunks': 1},
        'snap:0': '',
      });
      expect((await store.getSnapshot(_room))!.blob, '');
    });

    test('ignores a snapshot older than the stored one', () async {
      open(_snapshotAndLog());
      await save('old', 7);
      expect(storage.content, _snapshotAndLog());

      open(_snapshotOnly());
      await save('old', 11);
      expect(storage.content, _snapshotOnly());
    });

    test('ignores a snapshot beyond the last change', () async {
      open(_snapshotAndLog());
      await save('ahead', 13);
      expect(storage.content, _snapshotAndLog());

      open();
      await save('ahead', 1);
      expect(storage.content, isEmpty);
    });

    test('replaces a snapshot with the same upToSeq', () async {
      open(_snapshotAndLog());

      await save('same', 8);

      expect(storage.content, {
        'log:0000000009': 'c9',
        'log:0000000010': 'c10',
        'log:0000000011': 'c11',
        'log:0000000012': 'c12',
        'meta': {'seq': 12, 'snapChunks': 1},
        'snap:0': 'same',
      });
    });
  });

  test('deleteRoom leaves no key', () async {
    open(_snapshotAndLog());

    await store.deleteRoom(_room);

    expect(storage.content, isEmpty);
  });

  group('a write that fails changes nothing', () {
    final operations = <String, Future<void> Function()>{
      'append': () => store.append(_room, ['c13', 'c14']),
      'saveSnapshot': () => save('a' * _chunk + 'b', 10),
      'deleteRoom': () => store.deleteRoom(_room),
    };
    for (final MapEntry(key: name, value: run) in operations.entries) {
      test(name, () async {
        open(_snapshotAndLog());
        var writes = 0;
        storage.beforeWrite = (_) => writes += 1;
        await run();
        final total = writes;
        expect(total, greaterThan(2));

        for (var failing = 1; failing <= total; failing += 1) {
          open(_snapshotAndLog());
          final error = StateError('write $failing');
          writes = 0;
          storage.beforeWrite = (_) {
            writes += 1;
            if (writes == failing) {
              throw error;
            }
          };

          await expectLater(run(), throwsA(same(error)));

          expect(storage.content, _snapshotAndLog(), reason: '$error');
        }
      });
    }
  });

  group('during a restore', () {
    test('answers empty without reading, then reads again', () async {
      open(_snapshotAndLog());
      isRestoring = true;

      expect(await _answers(store), {
        'lastSeq': 0,
        'logLength': 0,
        'log': isEmpty,
        'logAfterSnapshot': isEmpty,
        'snapshot': isNull,
        'roomIds': isEmpty,
      });
      expect(storage.readKeys, isEmpty);

      isRestoring = false;
      expect(await store.lastSeq(_room), 12);
      expect(await store.logLength(_room), 4);
    });

    test('a write still starts from what is stored', () async {
      open(_snapshotAndLog());
      isRestoring = true;

      expect(await store.append(_room, ['c13']), 13);
      await save('old', 7);

      expect(storage.content, {
        ..._snapshotAndLog(),
        'log:0000000013': 'c13',
        'meta': {'seq': 13, 'snapChunks': 3},
      });
    });
  });

  test('another room is a StateError, and nothing is read or written',
      () async {
    open(_snapshotAndLog());
    const snapshot = RelaySnapshotRecord(blob: 'other', upToSeq: 12);

    for (final restoring in [false, true]) {
      isRestoring = restoring;
      await expectLater(store.append('other', ['c']), throwsStateError);
      await expectLater(store.readLog('other'), throwsStateError);
      await expectLater(store.logLength('other'), throwsStateError);
      await expectLater(store.lastSeq('other'), throwsStateError);
      await expectLater(store.getSnapshot('other'), throwsStateError);
      await expectLater(
        store.saveSnapshot('other', snapshot),
        throwsStateError,
      );
      await expectLater(store.deleteRoom('other'), throwsStateError);
    }

    expect(storage.readKeys, isEmpty);
    expect(storage.content, _snapshotAndLog());
  });

  for (final seed in [1, 2, 3]) {
    test('answers like InMemoryRelayStore, seed $seed', () async {
      final random = Random(seed);
      final reference = InMemoryRelayStore();
      const lengths = [0, 1, _chunk - 1, _chunk, _chunk + 1, 2 * _chunk + 1];
      var saved = 0;
      var ignored = 0;

      for (var step = 0; step < 100; step += 1) {
        final String description;
        final Future<void> Function(RelayStore store) run;
        final kind = random.nextInt(20);
        if (kind == 0) {
          description = 'deleteRoom';
          run = (store) => store.deleteRoom(_room);
        } else if (kind < 11) {
          final blobs = [
            for (var i = 0; i <= random.nextInt(4); i += 1) 'c$step.$i',
          ];
          description = 'append ${blobs.length}';
          run = (store) async {
            final seq = await store.append(_room, blobs);
            expect(seq, await store.lastSeq(_room));
          };
        } else {
          final lastSeq = await reference.lastSeq(_room);
          final upToSeq = max(0, lastSeq + 1 - random.nextInt(8));
          final stored = (await reference.getSnapshot(_room))?.upToSeq ?? 0;
          upToSeq > lastSeq || upToSeq < stored ? ignored += 1 : saved += 1;
          final snapshot = RelaySnapshotRecord(
            blob: '${step % 10}' * lengths[random.nextInt(lengths.length)],
            upToSeq: upToSeq,
          );
          description = 'saveSnapshot up to $upToSeq';
          run = (store) => store.saveSnapshot(_room, snapshot);
        }

        await run(reference);
        await run(store);

        expect(
          await _answers(store),
          await _answers(reference),
          reason: 'step $step: $description',
        );
      }

      expect(saved, greaterThan(5));
      expect(ignored, greaterThan(5));
    });
  }
}
