// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:greyhound_core/greyhound_core.dart';

/// The key of a room, as this device saves it.
class SavedRoomKey {
  /// Creates the object to save [key].
  const SavedRoomKey(this.key);

  /// Reads what [toJson] wrote; `null` when [json] is something else.
  static SavedRoomKey? tryFromJson(Object? json) => switch (json) {
    {_passwordKey: final String password, _tokenKey: final String token} =>
      SavedRoomKey(RoomKey(password: password, token: token)),
    _ => null,
  };

  static const _passwordKey = 'password';
  static const _tokenKey = 'token';

  /// The key.
  final RoomKey key;

  /// What [tryFromJson] reads. It holds the password in clear.
  Map<String, String> toJson() => {
    _passwordKey: key.password,
    _tokenKey: key.token,
  };
}
