// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

final _roomPath = RegExp(r'^/room/([A-Za-z0-9_-]{1,128})$');

/// What the Worker does with a request.
sealed class RequestOutcome {}

/// The request opens a WebSocket on a room.
final class RoomRequest extends RequestOutcome {
  /// Opens [room].
  RoomRequest(this.room);

  /// The room id, from the path.
  final String room;
}

/// The request gets a plain HTTP answer.
final class RejectedRequest extends RequestOutcome {
  /// Answers [status] with [body].
  RejectedRequest(this.status, this.body);

  /// The HTTP status.
  final int status;

  /// The text of the answer.
  final String body;
}

/// Decides what to do with a request for [path].
///
/// Only `/room/<id>` is served, and the id is 1 to 128 letters, digits, `_`
/// or `-`. [allowedOrigins] lists the browser origins that may connect, split
/// by commas. Localhost, and a request without an [origin], always pass.
/// [upgrade] is the `Upgrade` header.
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
