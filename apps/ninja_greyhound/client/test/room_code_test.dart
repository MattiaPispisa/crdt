// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter_test/flutter_test.dart';
import 'package:ninja_greyhound_client/room_code.dart';

void main() {
  // Computed with Python:
  //   base64.urlsafe_b64encode(hashlib.pbkdf2_hmac(
  //     'sha256', password.encode(), b'ninja-greyhound/v1/' + room, 600000, 32))
  test('deriveRoomCode gives the code of the reference vectors', () async {
    expect(
      await deriveRoomCode(roomId: 'abc123', password: 'correct horse'),
      'fqK4hvZUCYnja3ACfMQQ5bgndWZHG6AMQzg14935Dd8=',
    );
    expect(
      await deriveRoomCode(roomId: 'my-room', password: 'pässwörd-日本'),
      'FFHBI4W_8N_tT2BhLlZuT_oGLeLe7mgqz10hGpFkLUQ=',
    );
  });
}
