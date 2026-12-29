// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

final _roomPath = RegExp(r'^/room/([A-Za-z0-9_-]{1,128})$');

sealed class RequestOutcome {}

final class RoomRequest extends RequestOutcome {
  RoomRequest(this.room);

  final String room;
}

final class RejectedRequest extends RequestOutcome {
  RejectedRequest(this.status, this.body);

  final int status;
  final String body;
}

RequestOutcome decideRequest({
  required String path,
  required String? origin,
  required String? upgrade,
  required String? allowedOrigins,
}) {
  final room = _roomPath.firstMatch(path)?.group(1);
  if (room == null) {
    return RejectedRequest(404, 'not found');
  }
  if (!_isAllowed(origin, allowedOrigins)) {
    return RejectedRequest(403, 'origin not allowed');
  }
  if (upgrade?.toLowerCase() != 'websocket') {
    return RejectedRequest(426, 'expected websocket upgrade');
  }
  return RoomRequest(room);
}

// Only a browser sends an Origin that another site cannot forge. Other clients
// send none.
bool _isAllowed(String? origin, String? allowedOrigins) {
  if (origin == null || origin.isEmpty) {
    return true;
  }
  final uri = Uri.tryParse(origin);
  if (uri == null || !uri.hasScheme) {
    return false;
  }
  if (uri.host == 'localhost' || uri.host == '127.0.0.1') {
    return true;
  }
  return (allowedOrigins ?? '')
      .split(',')
      .map((allowed) => allowed.trim())
      .contains(origin);
}
