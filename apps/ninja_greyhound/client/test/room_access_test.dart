// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:ninja_greyhound_client/room_access.dart';

/// A client whose refusal the test sets.
class _RefusedClient implements TransportPeerClient {
  _RefusedClient(String code)
    : signalingRefusal = ErrorMessage(
        documentId: 'abc123',
        code: code,
        message: 'no',
      );

  @override
  final ErrorMessage signalingRefusal;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final access = NinjaRoomAccess();

  test('a proposed password is long, random and easy to read', () {
    final proposed = {for (var i = 0; i < 200; i++) access.proposePassword()};

    expect(proposed, hasLength(200));
    for (final password in proposed) {
      expect(password, matches(RegExp(r'^[a-zA-Z2-9]{16}$')));
      expect(password, isNot(matches(RegExp('[ilo]', caseSensitive: false))));
      expect(access.parsePassword(password), password);
    }
  });

  test('a password has 8 characters, without the blanks around it', () {
    expect(access.parsePassword('1234567'), isNull);
    expect(access.parsePassword('  1234567  '), isNull);
    expect(access.parsePassword(' \n12345678\t'), '12345678');
    expect(access.parsePassword(' my own words '), 'my own words');
    // Characters, not UTF-16 units.
    expect(access.parsePassword('\u{1F977}' * 7), isNull);
    expect(access.parsePassword('\u{1F977}' * 8), '\u{1F977}' * 8);
  });

  group('invites', () {
    test('carry the password encoded, after the #', () {
      const password = 'a b+c&d=é#?/%';
      final invite = access.inviteTo('abc123', password);

      expect(
        invite,
        'https://mattiapispisa.it/crdt/ninja_greyhound/#/room/abc123'
        '?key=a%20b%2Bc%26d%3D%C3%A9%23%3F%2F%25',
      );
      final read = access.readInvite(Uri.parse(invite))!;
      expect(read.roomId, 'abc123');
      expect(read.password, password);
      expect('$read', isNot(contains(password)));
    });

    test('are read from any address of a room', () {
      for (final (address, password) in [
        ('http://localhost:5001/#/room/AbC123?key=secret-word', 'secret-word'),
        ('/room/abc123?key=secret-word', 'secret-word'),
        ('https://example.com/#/room/abc123', null),
        // Cut on the way: the room is still known.
        ('https://example.com/#/room/abc123?key=sec', null),
        ('https://example.com/#/room/abc123?key=%FF', null),
      ]) {
        final read = access.readInvite(Uri.parse(address));
        expect(read?.roomId, 'abc123', reason: address);
        expect(read?.password, password, reason: address);
      }
    });

    test('are refused when they name no room', () {
      for (final address in [
        '',
        'https://example.com/',
        'https://example.com/#/rooms?key=secret-word',
        'https://example.com/#/room/?key=secret-word',
        'https://example.com/#/room/a!?key=secret-word',
        'https://example.com/#/room/%FF?key=secret-word',
        'mailto:somebody@example.com',
      ]) {
        expect(access.readInvite(Uri.parse(address)), isNull, reason: address);
      }
    });
  });

  test('the refusals of the signaling server are translated', () {
    RoomRefusalReason? reasonOf(String code) =>
        access.refusalOf(_RefusedClient(code))?.reason;

    expect(reasonOf('JOIN_REFUSED'), RoomRefusalReason.password);
    expect(reasonOf('ROOM_FULL'), RoomRefusalReason.full);
    expect(reasonOf('PEER_REPLACED'), RoomRefusalReason.replaced);
    expect(reasonOf('UNSUPPORTED_PROTOCOL_VERSION'), isNull);

    final client = _RefusedClient('ROOM_FULL');
    expect(access.refusalOf(client)!.source, same(client.signalingRefusal));
  });

  test('a client that was never refused has no refusal', () {
    final document = CRDTDocument(documentId: 'abc123');
    final client = access.createClient(
      document,
      [],
      const RoomKey(password: 'secret-word', token: 'code'),
    );
    addTearDown(document.dispose);
    addTearDown(client.dispose);

    expect(access.refusalOf(client), isNull);
  });
}
