// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:flutter/foundation.dart';

const _iterations = 600000;
const _bits = 256;

/// The code that opens the room [roomId] with [password], in base64url.
///
/// It is PBKDF2-HMAC-SHA256 over the UTF-8 bytes of [password], as they are:
/// no Unicode normalization. It takes about a second, away from the UI.
Future<String> deriveRoomCode({
  required String roomId,
  required String password,
}) => compute(_derive, (roomId: roomId, password: password));

Future<String> _derive(({String roomId, String password}) input) async {
  // On the web `compute` stays on the main thread, and the work is in Web
  // Crypto. Elsewhere this isolate is free: it needs no pauses, which cost a
  // quarter of the time.
  final algorithm = kIsWeb
      ? Pbkdf2.hmacSha256(iterations: _iterations, bits: _bits)
      : DartPbkdf2(
          macAlgorithm: Hmac.sha256(),
          iterations: _iterations,
          bits: _bits,
          pauseFrequency: 0,
        );
  final key = await algorithm.deriveKey(
    secretKey: SecretKey(utf8.encode(input.password)),
    nonce: utf8.encode('ninja-greyhound/v1/${input.roomId}'),
  );
  return base64Url.encode(await key.extractBytes());
}
