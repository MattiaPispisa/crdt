// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:math';

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show createPeerConnection;
import 'package:greyhound_core/greyhound_core.dart';

import 'package:ninja_greyhound_client/room_code.dart';
import 'package:ninja_greyhound_client/room_key_store.dart';

/// WebSocket endpoint of the signaling server.
///
/// Override at build time with
/// `--dart-define=NINJA_SIGNALING=wss://your-worker.example.com`.
const String kSignalingUrl = String.fromEnvironment(
  'NINJA_SIGNALING',
  defaultValue: 'ws://localhost:8788',
);

/// How often the signaling server is pinged.
const Duration kSignalingPingInterval = Duration(seconds: 60);

/// The silence after which the signaling connection counts as lost.
const Duration kSignalingPingTimeout = Duration(seconds: 150);

/// The address of the web app, which the invites lead to.
const String kAppUrl = 'https://mattiapispisa.it/crdt/ninja_greyhound/';

// No 0/O, 1/l/I: they are easy to confuse when a password is copied by hand.
const _alphabet = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ23456789';
const _proposedLength = 16;

/// The WebSocket URL of a room on the signaling server.
///
/// Appends the `/room/<id>` path and normalizes http(s) schemes to ws(s).
String roomUrl(String serverUrl, String roomId) {
  final uri = Uri.parse('$serverUrl/room/$roomId');
  return uri
      .replace(
        scheme: switch (uri.scheme) {
          'https' => 'wss',
          'http' => 'ws',
          _ => uri.scheme,
        },
      )
      .toString();
}

/// Opens a room only with its password.
///
/// The signaling server compares a code derived from it, see [deriveRoomCode].
class NinjaRoomAccess extends RoomAccess {
  /// Creates the access, with the keys saved on this device.
  NinjaRoomAccess() : _keys = RoomKeyStore();

  final RoomKeyStore _keys;

  @override
  int get minPasswordLength => 8;

  @override
  String proposePassword() {
    final random = Random.secure();
    return [
      for (var i = 0; i < _proposedLength; i++)
        _alphabet[random.nextInt(_alphabet.length)],
    ].join();
  }

  /// Blanks around a password are noise from copy and paste. Everything else
  /// counts, letter case included.
  @override
  String? parsePassword(String typed) {
    final password = typed.trim();
    return password.runes.length < minPasswordLength ? null : password;
  }

  @override
  Future<RoomKey> createKey(String roomId, String password) async => RoomKey(
    password: password,
    token: await deriveRoomCode(roomId: roomId, password: password),
  );

  @override
  Future<RoomKey?> savedKey(String roomId) => _keys.read(roomId);

  @override
  Future<void> saveKey(String roomId, RoomKey key) => _keys.write(roomId, key);

  /// Deletes the key of [roomId] from this device.
  Future<void> forgetKey(String roomId) => _keys.delete(roomId);

  @override
  String inviteTo(String roomId, String password) =>
      '$kAppUrl#/room/$roomId?key=${Uri.encodeComponent(password)}';

  @override
  RoomInvite? readInvite(Uri address) {
    try {
      // The app keeps its location after the `#`.
      final location = address.hasFragment
          ? Uri.parse(address.fragment)
          : address;
      final [first, id, ...] = [...location.pathSegments, '', ''];
      final roomId = first == 'room' ? parseRoomId(id) : null;
      return roomId == null
          ? null
          : RoomInvite(roomId: roomId, password: _passwordOf(location));
    } on FormatException {
      return null;
    }
  }

  String? _passwordOf(Uri location) {
    try {
      return parsePassword(location.queryParameters['key'] ?? '');
    } on FormatException {
      return null;
    }
  }

  @override
  CRDTSyncClient createClient(
    CRDTDocument document,
    List<ClientSyncPlugin> plugins,
    RoomKey key,
  ) {
    final url = roomUrl(kSignalingUrl, document.documentId);
    loggerFor(LogScope.sync).info('Peer client created for $url');
    return WebRtcPeerClient(
      url: url,
      document: document,
      createPeerConnection: createPeerConnection,
      token: key.token,
      plugins: plugins,
      signalingPingInterval: kSignalingPingInterval,
      signalingPingTimeout: kSignalingPingTimeout,
    );
  }

  @override
  RoomRefusal? refusalOf(CRDTSyncClient client) {
    final refusal = (client as TransportPeerClient).signalingRefusal;
    final reason = switch (refusal?.code) {
      SignalingProtocol.errorJoinRefused => RoomRefusalReason.password,
      SignalingProtocol.errorRoomFull => RoomRefusalReason.full,
      SignalingProtocol.errorPeerReplaced => RoomRefusalReason.replaced,
      _ => null,
    };
    return reason == null ? null : RoomRefusal(reason, source: refusal!);
  }
}
