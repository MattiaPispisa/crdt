// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:crdt_lf_sync/signaling_server.dart';
import 'package:crypto/crypto.dart';
import 'package:greyhound_worker/greyhound_worker.dart';
import 'package:ninja_greyhound_server/src/attempts.dart';

const _codeHash = 'codeHash';

/// The `authorize` of the `SignalingHost` of [room].
///
/// The code is read from the open connections only: it is free once they are
/// gone, a refused one included.
SignalingAuthorize accessCodeCheck(HibernatingRoom room, Attempts attempts) =>
    (name, _, token) {
      // A saved join has no token, and was let in already.
      if (room.isRestoring) {
        return true;
      }
      final connection = room.currentConnection!;
      final address = connection.address ?? '';
      if (name != connection.room ||
          token == null ||
          token.isEmpty ||
          attempts.isBlocked(address)) {
        return false;
      }

      // No `await` from the read to the write: two first joins would set two
      // codes.
      final hash = base64Encode(sha256.convert(utf8.encode(token)).bytes);
      final code = room.connections
          .map((each) => each.data[_codeHash])
          .whereType<String>()
          .firstOrNull;
      if (code != null && !_isSame(code, hash)) {
        attempts.fail(address);
        return false;
      }
      connection.putData(_codeHash, hash);
      // An attachment that cannot be saved closes the connection.
      return connection.isConnected;
    };

// In constant time, so that the time of an answer tells nothing about the code.
bool _isSame(String code, String other) {
  var difference = code.length ^ other.length;
  for (var i = 0; i < code.length && i < other.length; i++) {
    difference |= code.codeUnitAt(i) ^ other.codeUnitAt(i);
  }
  return difference == 0;
}
