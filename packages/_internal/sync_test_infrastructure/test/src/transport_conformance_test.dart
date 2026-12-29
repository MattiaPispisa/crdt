// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

const _whole = 'a sent message arrives whole';
const _peerWhole = 'a received message arrives whole';
const _order = 'each send is one event, in order';
const _peerOrder = 'each send of the peer is one event, in order';
const _close = 'its close reaches the peer, after the messages sent';
const _ownEnd = 'its close ends incoming';
const _peerEnd = 'the close of the peer ends incoming, after its messages';
const _peerClosed = 'is not connected after the close of the peer';
const _sendAfterClose = 'a send after its close fails';
const _sendAfterEnd = 'a send after the close of the peer fails';

/// The clauses each transport of `broken_transports.dart` makes fail, and no
/// other.
const _mustFail = {
  'is never connected': {'is connected once open'},
  'loses the empty messages it sends': {_whole},
  'loses the empty messages it receives': {_peerWhole},
  'sends text': {_whole},
  'receives text': {_peerWhole},
  'cuts a large message it sends': {_whole},
  'cuts a large message it receives': {_peerWhole},
  'splits what it sends': {_whole, _order},
  'glues what it receives': {_peerOrder},
  'sends the last message first': {_order},
  'does not tell the peer it closes': {_close, _sendAfterClose},
  'closes before its messages leave': {_close},
  'stays connected after its close': {'is not connected after its close'},
  'keeps incoming open after its close': {_ownEnd},
  'reports its own close': {_ownEnd},
  // Each of these clauses waits for that close.
  'does not see the peer close': {
    _peerEnd,
    _peerClosed,
    'closes after the peer did',
    _sendAfterEnd,
  },
  'drops what came before the peer closed': {_peerEnd},
  'loses the messages of an early close': {_peerEnd},
  'stays connected after the peer closed': {_peerClosed},
  'does not report the close code': {_peerEnd},
  'reports no close': {_ownEnd, _peerEnd},
  'refuses a second close': {'closes more than once'},
  'waits forever on a second close': {'closes more than once'},
  'refuses to close after the peer': {'closes after the peer did'},
  'sends after its close': {_sendAfterClose},
  'drops a send after its close': {_sendAfterClose},
  'drops a send after the peer closed': {_sendAfterEnd},
  'fails a send after a close': {
    'a send after its close is dropped',
    'a send after the close of the peer is dropped',
  },
};

void main() {
  group('the suite fails on a transport that', () {
    late Map<String, Set<String>> failed;

    setUpAll(() async => failed = await _runBrokenTransports());

    test('is broken, and on no other', () {
      expect(failed.keys.toSet(), _mustFail.keys.toSet());
    });

    _mustFail.forEach((transport, clauses) {
      test(transport, () => expect(failed[transport], clauses));
    });
  });
}

/// The clauses that failed, for each transport of `broken_transports.dart`.
Future<Map<String, Set<String>>> _runBrokenTransports() async {
  final process = await Process.run(
    Platform.resolvedExecutable,
    ['test', '--reporter=json', 'test/src/utils/broken_transports.dart'],
  );

  final names = <int, String>{};
  final failed = <String, Set<String>>{};
  for (final line in const LineSplitter().convert(process.stdout as String)) {
    // `dart test` can print other lines among the events.
    if (!line.startsWith('{')) {
      continue;
    }
    final event = jsonDecode(line) as Map<String, dynamic>;
    switch (event['type']) {
      case 'testStart':
        final test = event['test'] as Map<String, dynamic>;
        names[test['id'] as int] = test['name'] as String;
      case 'testDone' when event['result'] != 'success':
        final [transport, clause] =
            names[event['testID']]!.split(' conformance ');
        failed.putIfAbsent(transport, () => {}).add(clause);
    }
  }
  return failed;
}
