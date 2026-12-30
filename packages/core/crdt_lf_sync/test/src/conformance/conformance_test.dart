// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'broken_systems.dart';
import 'sync_conformance.dart';
import 'sync_conformance_test.dart' show syncModes;

const _sameTime = 'edits made at the same time reach everyone';
const _offline = 'edits made offline reach everyone on the return';
const _closing = 'an edit made just before the client closes is not lost';
const _cut = 'a connection cut during an exchange loses nothing';
const _late = 'a client that joins late gets everything';
const _comesBack = 'a client that leaves and comes back catches up';
const _deletion = 'a deletion holds against edits made at the same time';
const _large = 'a message larger than a frame arrives';
const _repeated = 'repeated disconnects and connects leave one connection';
const _transaction = 'a transaction arrives whole';
const _presence = 'the presence of a client reaches the others';
const _snapshot =
    'a server snapshot loses nothing of who is online, offline or late';
const _stops =
    'a client stops when only its snapshot holds what the server lacks';
const _goesOn = 'a stopped client goes on once another brings the changes back';
const _wholeFrames = 'a server that does not join fragments gets whole frames';
const _ping = 'a ping goes between the fragments of a large message';
const _serverLimit =
    'a message over the limit of the server is refused with a fault';
const _clientLimit = 'a first state over the limit of the client stops it';
const _aligned = 'nothing is lost when the server takes an aligned snapshot';
const _restart = 'nothing is lost when the server restarts on what it stored';
const _compactedRestart =
    'nothing is lost when the server restarts on a compacted copy';
const _relayRestart =
    'nothing is lost when the relay restarts on what it stored';
const _signalingRestart = 'nothing is lost when the signaling host restarts';
const _deadLink = 'nothing is lost when a link dies and nobody notices';
const _hangingDial = 'nothing is lost when a dial hangs';
const _onePerPair = 'each pair of peers has one connection, which works';
const _release =
    'nothing is lost when the server releases the document from memory';

/// The scenarios each system of `broken_systems.dart` makes fail, with a part
/// of the failure. The other scenarios pass on it.
const _failures = <String, Map<String, String>>{
  'loses a change that crosses another': {
    _sameTime: FinalChecks.edits,
    _aligned: FinalChecks.edits,
    _compactedRestart: FinalChecks.edits,
  },
  'loses the edits of an offline client': {
    _offline: FinalChecks.edits,
    _deletion: FinalChecks.edits,
    _snapshot: FinalChecks.edits,
    _goesOn: FinalChecks.connected,
    _aligned: FinalChecks.edits,
    _compactedRestart: FinalChecks.edits,
  },
  'loses the edits of a cut connection': {_cut: FinalChecks.edits},
  'loses the edits of a client that left': {
    _comesBack: FinalChecks.edits,
    _repeated: FinalChecks.edits,
    _goesOn: FinalChecks.edits,
  },
  'loses the edits a client opens with': {_closing: FinalChecks.edits},
  'serves no history to a new client': {_late: FinalChecks.edits},
  'loses the deletions': {_deletion: FinalChecks.edits},
  'forgets a deletion it made itself': {_deletion: FinalChecks.version},
  'loses a fragment': {
    _large: 'the reader gets the message',
    _ping: 'fragment 2 of 16 out of order',
    _clientLimit: 'the state is too large',
  },
  'keeps the session of a client that left often': {
    _repeated: 'the server has one session per client',
  },
  'loses the title': {_transaction: "Expected: 'title'"},
  'keeps no title on the server': {
    _transaction: '${FinalChecks.server}: version',
  },
  'loses the presence': {_presence: "Expected: ['first']"},
  'reports a fault for nothing': {_presence: FinalChecks.faults},
  'swaps two characters': {_sameTime: FinalChecks.order},
  'shows a character twice': {
    _sameTime: '${FinalChecks.edits}: client 000000000003, twice',
  },
  'keeps a character twice on the server': {
    _sameTime: '${FinalChecks.server}, twice',
  },
  'keeps two characters swapped on the server': {
    _sameTime: '${FinalChecks.server}, in order',
  },
  'loses the snapshots': {
    _snapshot: FinalChecks.edits,
    _aligned: FinalChecks.edits,
    _compactedRestart: FinalChecks.edits,
  },
  'claims to hold every change': {
    _stops: '<ConnectionStatus.error>',
    _goesOn: '<ConnectionStatus.error>',
  },
  'leaves a stopped client without a state': {
    _goesOn: FinalChecks.connected,
  },
  'joins fragments but says it does not': {_wholeFrames: 'Expected: empty'},
  'sends no ping': {_ping: 'WhereTypeIterable<PingMessage>:[]'},
  'has no limit on the server': {_serverLimit: 'MESSAGE_TOO_LARGE'},
  'has no limit on the client': {_clientLimit: 'the state is too large'},
  'stays down after a restart': {_restart: FinalChecks.connected},
  'deletes a document it releases': {_release: FinalChecks.edits},
  'has no server': {},
  'loses an ack of the relay': {
    _transaction:
        'a connected client waits only for the ack of a refused change',
  },
  'has a relay that stays down after a restart': {
    _relayRestart: FinalChecks.connected,
  },
  'has a signaling host that stays down after a restart': {
    _signalingRestart: FinalChecks.connected,
  },
  'has peers that keep a dead link': {_deadLink: _onePerPair},
  'has peers that wait for a dial without end': {_hangingDial: _onePerPair},
};

/// What the random runs of a profile must report on each system of
/// `brokenInRandomRuns`. The runs of a profile left out pass on it.
const _randomFailures = <String, Map<RandomProfile, String>>{
  'acts at random': {
    RandomProfile.quiet: RandomChecks.repeats,
    RandomProfile.hostile: RandomChecks.repeats,
  },
  'deletes a character': {
    RandomProfile.quiet: RandomChecks.held,
    RandomProfile.hostile: RandomChecks.held,
  },
  'brings a deleted character back': {
    RandomProfile.quiet: RandomChecks.deleted,
    RandomProfile.hostile: RandomChecks.deleted,
  },
  'takes a snapshot in a quiet run': {
    RandomProfile.quiet: RandomChecks.noSnapshot,
  },
  'loses the changes for the last client': {
    RandomProfile.quiet: FinalChecks.edits,
    RandomProfile.hostile: RandomChecks.served,
  },
  'writes a character again': {
    RandomProfile.quiet: FinalChecks.edits,
    RandomProfile.hostile: FinalChecks.edits,
  },
  'asks for a lost change without end': {
    RandomProfile.quiet: FinalChecks.frames,
    RandomProfile.hostile: FinalChecks.frames,
  },
  'keeps the session of a client that left': {
    RandomProfile.quiet: 'the server has one session per client',
    RandomProfile.hostile: 'the server has one session per client',
  },
  'reports no fault': {RandomProfile.hostile: RandomChecks.fault},
  'reports the wrong kind of fault': {
    RandomProfile.quiet: FinalChecks.faults,
    RandomProfile.hostile: FinalChecks.faults,
  },
  'forgets what it holds': {RandomProfile.hostile: RandomChecks.excuse},
  'makes up a concurrent snapshot': {
    RandomProfile.hostile: RandomChecks.excuse,
  },
  'has no server': {},
  'has clients that stop at the first loss': {
    RandomProfile.quiet: FinalChecks.connected,
    RandomProfile.hostile: RandomChecks.fault,
  },
  'has relay clients that stop at the first loss': {
    RandomProfile.quiet: FinalChecks.connected,
    RandomProfile.hostile: RandomChecks.fault,
  },
  'has peers that stop at the first loss': {
    RandomProfile.quiet: FinalChecks.connected,
    RandomProfile.hostile: FinalChecks.connected,
  },
  'has a relay that keeps the session of a client that left': {
    RandomProfile.quiet: 'the server has one session per client',
    RandomProfile.hostile: 'the server has one session per client',
  },
  'has a relay that forgets what it holds': {
    RandomProfile.hostile: RandomChecks.excuse,
  },
  'has a relay that makes up a concurrent snapshot': {
    RandomProfile.hostile: RandomChecks.excuse,
  },
  'has a relay that claims to hold what a client pruned': {
    RandomProfile.hostile: RandomChecks.served,
  },
  'has peers that forget who left for good': {
    RandomProfile.quiet: FinalChecks.edits,
    RandomProfile.hostile: FinalChecks.edits,
  },
  'has two peers that never hear each other': {
    RandomProfile.quiet: 'each peer has a link with every other',
    RandomProfile.hostile: 'each peer has a link with every other',
  },
  'has peers that report the wrong kind of fault': {
    RandomProfile.quiet: FinalChecks.faults,
    RandomProfile.hostile: FinalChecks.faults,
  },
  'has peers that prune': {
    RandomProfile.quiet: RandomChecks.noSnapshot,
    RandomProfile.hostile: RandomChecks.noSnapshot,
  },
};

void main() {
  test('every broken system has the failures it causes', () {
    expect(_failures.keys, unorderedEquals(brokenSystems.keys));
    expect(_randomFailures.keys, unorderedEquals(brokenInRandomRuns.keys));
  });

  test('every scenario of every mode has a broken system', () {
    final covered = {for (final broken in _failures.values) ...broken.keys};
    for (final MapEntry(key: mode, value: create) in syncModes.entries) {
      expect(scenariosOf(create()).difference(covered), isEmpty, reason: mode);
    }
  });

  test('every check after a scenario has a broken system', () {
    final covered = {
      for (final broken in _failures.values) ...broken.values,
      for (final broken in _randomFailures.values) ...broken.values,
    };
    final checks = {
      ...FinalChecks.all,
      for (final create in syncModes.values) ...create().extraChecks.keys,
    };
    for (final check in checks) {
      expect(covered, contains(startsWith(check)));
    }
  });

  test('every check of the random runs has a broken system', () {
    final covered = {
      for (final broken in _randomFailures.values) ...broken.values,
    };
    expect(covered, containsAll(RandomChecks.all));
  });

  group(
    'the suite fails for its reason on a system that',
    () {
      late Map<String, _Result> results;

      setUpAll(() async => results = await _runBrokenSystems());

      _failures.forEach((system, failures) {
        test(system, () {
          final prefix = '$system ';
          expect(
            {
              for (final MapEntry(key: name, value: result) in results.entries)
                if (name.startsWith(prefix) && result.errors.isNotEmpty)
                  name.substring(prefix.length): result.errors.join('\n'),
            },
            {
              for (final MapEntry(key: scenario, value: reason)
                  in failures.entries)
                scenario: contains(reason),
            },
          );
        });
      });

      _randomFailures.forEach((system, failures) {
        test('$system, in the random runs', () {
          for (final profile in RandomProfile.values) {
            final prefix = '$system ${profile.title} ';
            final errors = [
              for (final MapEntry(key: name, value: result) in results.entries)
                if (name.startsWith(prefix)) ...result.errors,
            ];
            final failure = failures[profile];
            expect(
              errors,
              failure == null ? isEmpty : contains(contains(failure)),
              reason: profile.title,
            );
          }
        });
      });

      test('has no server, which skips the scenarios that need one', () {
        final skipped = {
          for (final MapEntry(key: name, value: result) in results.entries)
            if (name.startsWith('has no server ') && result.skipReason != null)
              name: result.skipReason,
        };
        expect(skipped, {
          for (final scenario in [
            _snapshot,
            _stops,
            _goesOn,
            _wholeFrames,
            _serverLimit,
            _clientLimit,
          ])
            'has no server $scenario': 'it has no server',
          'has no server ${RandomProfile.hostile.title} '
                  'the server takes a snapshot or loses its data':
              'it has no server',
          'has no server ${RandomProfile.hostile.title} '
              'a client takes a snapshot': 'it cannot prune',
        });
      });
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

/// What one test of `broken_systems.dart` reported.
class _Result {
  _Result(this.skipReason) : errors = [];

  final String? skipReason;
  final List<String> errors;
}

/// Runs the broken systems once, and gives the results by test name.
Future<Map<String, _Result>> _runBrokenSystems() async {
  final process = await Process.run(
    Platform.resolvedExecutable,
    [
      'test',
      '--reporter=json',
      'test/src/conformance/broken_systems.dart',
    ],
  );

  final names = <int, String>{};
  final results = <String, _Result>{};
  for (final line in const LineSplitter().convert(process.stdout as String)) {
    if (!line.startsWith('{')) {
      continue;
    }
    switch (jsonDecode(line)) {
      case {
          'type': 'testStart',
          'test': {
            'id': final int id,
            'name': final String name,
            'metadata': {'skipReason': final String? skipReason},
          },
        }:
        names[id] = name;
        results[name] = _Result(skipReason);
      case {
          'type': 'error',
          'testID': final int id,
          'error': final String error,
        }:
        results[names[id]]!.errors.add(error);
    }
  }
  return results;
}
