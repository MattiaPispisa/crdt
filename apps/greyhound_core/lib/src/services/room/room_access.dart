// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/plugins.dart';
import 'package:flutter/foundation.dart';

/// How an app lets people into its rooms with a password.
///
/// Give it to `GreyhoundConfig.access`. An app without it opens every room by
/// its id alone.
abstract class RoomAccess {
  /// Const base constructor.
  const RoomAccess();

  /// The fewest characters of a password.
  int get minPasswordLength;

  /// A new random password.
  String proposePassword();

  /// [typed] as a password, or `null` when it cannot be one.
  String? parsePassword(String typed);

  /// The key that opens [roomId] with [password]. It can take seconds.
  Future<RoomKey> createKey(String roomId, String password);

  /// The key kept on this device for [roomId], if any.
  Future<RoomKey?> savedKey(String roomId);

  /// Keeps [key] on this device as the key of [roomId].
  Future<void> saveKey(String roomId, RoomKey key);

  /// The address that lets somebody into [roomId] with [password].
  String inviteTo(String roomId, String password);

  /// The room [address] leads to, or `null` when it leads to none.
  RoomInvite? readInvite(Uri address);

  /// Creates the sync client of a room, carrying `plugins`, with the token of
  /// [key].
  ///
  /// The room id is `document.documentId`.
  CRDTSyncClient createClient(
    CRDTDocument document,
    List<ClientSyncPlugin> plugins,
    RoomKey key,
  );

  /// The last refusal [client] got from the server, also when it is over.
  RoomRefusal? refusalOf(CRDTSyncClient client);
}

/// What opens a room: the password, and the token the server compares.
@immutable
class RoomKey {
  /// Creates a key.
  const RoomKey({required this.password, required this.token});

  /// The password people share.
  final String password;

  /// The code derived from [password], sent to the server.
  final String token;

  /// Hides the values, so a key never ends up in a log.
  @override
  String toString() => 'RoomKey(***)';
}

/// The room an address leads to.
@immutable
class RoomInvite {
  /// Creates an invite to [roomId].
  const RoomInvite({required this.roomId, this.password});

  /// The room.
  final String roomId;

  /// Its password; `null` when the address has no usable one.
  final String? password;

  /// Hides the password, so it never ends up in a log.
  @override
  String toString() => 'RoomInvite($roomId)';
}

/// Why a server keeps this device out of a room.
enum RoomRefusalReason {
  /// The password is not the one in use now. The client stopped.
  password,

  /// No place left. The client tries again by itself.
  full,

  /// The same room was opened in another tab. The client stopped.
  replaced,
}

/// One refusal of a server.
@immutable
class RoomRefusal {
  /// Creates a refusal for [reason], translated from [source].
  const RoomRefusal(this.reason, {required this.source});

  /// Why.
  final RoomRefusalReason reason;

  /// The object of the client this comes from. Its identity tells a new refusal
  /// from an old one.
  final Object source;
}
