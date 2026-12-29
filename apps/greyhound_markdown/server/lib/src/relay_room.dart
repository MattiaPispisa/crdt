// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/relay_server.dart';
import 'package:greyhound_markdown_server/src/room_relay_store.dart';
import 'package:greyhound_worker/greyhound_worker.dart';

// The largest message Cloudflare takes: an old client gets whole frames.
const _maxBufferSize = 32 * 1024 * 1024;

const _silenceLimit = Duration(seconds: 150);

/// Creates a relay room kept in [storage].
///
/// It serves a [RelaySessionHost] with presence. [logError] receives the
/// category of each error, and never its text.
WorkerRoom createRelayRoom(KeyValueStorage storage, LogError logError) {
  void log(Object error) => logError(_line(error));

  return HibernatingRoom(
    createHost: (room) {
      final host = RelaySessionHost(
        store: RoomRelayStore(
          storage,
          roomId: room.connections.first.room,
          isRestoring: () => room.isRestoring,
        ),
        maxBufferSize: _maxBufferSize,
        plugins: [ServerAwarenessPlugin()],
      );
      // An error event without an error tells what a client did, a departure
      // included.
      host.serverEvents.listen((event) {
        final error = event.error;
        if (event.type == ServerEventType.error && error != null) {
          log(error);
        }
      });
      return host;
    },
    openingType: RelayMessageType.relayHello.value,
    rebuildOpening: (json) {
      final hello = RelayHelloMessage.fromJson(json);
      return Opening(hello, hello.author);
    },
    presenceType: AwarenessMessageType.awarenessUpdate.value,
    silenceLimit: _silenceLimit,
    onError: (error, _) => log(error),
  );
}

// Only fixed words: an error can quote a frame, or the id of the room.
String _line(Object error) {
  final category = switch (error) {
    FormatException() || TypeError() => 'data',
    StateError() => 'state',
    _ => 'other',
  };
  return 'Relay error: $category';
}
