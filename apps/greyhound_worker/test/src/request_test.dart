// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_worker/greyhound_worker.dart';
import 'package:test/test.dart';

const _allowed = 'https://mattiapispisa.it';

RequestOutcome _decide({
  String path = '/room/abc',
  String? origin,
  String? upgrade = 'websocket',
  String? allowedOrigins = _allowed,
}) =>
    decideRequest(
      path: path,
      origin: origin,
      upgrade: upgrade,
      allowedOrigins: allowedOrigins,
    );

Matcher _room(String room) =>
    isA<RoomRequest>().having((r) => r.room, 'room', room);

Matcher _rejected(int status, String body) => isA<RejectedRequest>()
    .having((r) => r.status, 'status', status)
    .having((r) => r.body, 'body', body);

void main() {
  group('path', () {
    final longest = 'a' * 128;

    for (final id in ['abc', 'a', 'A-b_9', longest]) {
      test('names the room for /room/$id', () {
        expect(_decide(path: '/room/$id'), _room(id));
      });
    }

    for (final path in [
      '/',
      '/room',
      '/room/',
      '/room/a/',
      '/room/a/b',
      '/rooms/a',
      '/x/room/a',
      '/room/a.b',
      '/room/a%20b',
      '/room/a\n',
      '/room/${longest}a',
    ]) {
      test('answers 404 for ${Uri.encodeComponent(path)}', () {
        expect(_decide(path: path), _rejected(404, 'not found'));
      });
    }
  });

  group('origin', () {
    for (final origin in [
      null,
      '',
      'http://localhost',
      'http://localhost:8080',
      'https://127.0.0.1:5173',
      _allowed,
    ]) {
      test('lets "$origin" in', () {
        expect(_decide(origin: origin), _room('abc'));
      });
    }

    for (final origin in [
      'null',
      'https://mattiapispisa.it.evil.example',
      'https://evil.example',
      'http://mattiapispisa.it',
      'http://localhost.evil.example',
      'http://[::1',
    ]) {
      test('answers 403 for "$origin"', () {
        expect(
          _decide(origin: origin),
          _rejected(403, 'origin not allowed'),
        );
      });
    }

    test('reads a comma separated list with spaces', () {
      expect(
        _decide(
          origin: 'https://b.example',
          allowedOrigins: ' https://a.example , https://b.example,',
        ),
        _room('abc'),
      );
    });

    test('refuses "null" even when the list names it', () {
      expect(
        _decide(origin: 'null', allowedOrigins: 'null'),
        _rejected(403, 'origin not allowed'),
      );
    });

    test('allows only local origins without a list', () {
      expect(
        _decide(origin: _allowed, allowedOrigins: null),
        _rejected(403, 'origin not allowed'),
      );
      expect(
        _decide(origin: 'http://localhost', allowedOrigins: null),
        _room('abc'),
      );
    });
  });

  group('upgrade', () {
    test('ignores the case of the header', () {
      expect(_decide(upgrade: 'WebSocket'), _room('abc'));
    });

    for (final upgrade in [null, '', 'h2c']) {
      test('answers 426 for "$upgrade"', () {
        expect(
          _decide(upgrade: upgrade),
          _rejected(426, 'expected websocket upgrade'),
        );
      });
    }
  });

  group('order of the rules', () {
    test('the path comes before the origin', () {
      expect(
        _decide(path: '/', origin: 'null', upgrade: null),
        _rejected(404, 'not found'),
      );
    });

    test('the origin comes before the upgrade', () {
      expect(
        _decide(origin: 'null', upgrade: null),
        _rejected(403, 'origin not allowed'),
      );
    });
  });
}
