# CRDT Socket Sync

[![crdt_socket_sync_badge][crdt_socket_sync_badge]](https://pub.dev/packages/crdt_socket_sync)
[![pub points][pub_points]][pub_link]
[![pub likes][pub_likes]][pub_link]
[![codecov][codecov_badge]][codecov_link]
[![ci_badge][ci_badge]][ci_link]
[![License: MIT][license_badge]][license_link]
[![pub publisher][pub_publisher]][pub_publisher_link]

**Real-time sync for [`crdt_lf`](https://pub.dev/packages/crdt_lf) documents,
over WebSocket.** Every change reaches the other peers as it happens; a peer
that was offline catches up when it reconnects. It holds the implementations
of [`crdt_lf_sync`](https://pub.dev/packages/crdt_lf_sync) that depend on a
socket, and re-exports the `crdt_lf_sync` libraries it implements (client,
server, relay_client, relay_server, replica).

<div align="center">

[![Read the full documentation][docs_badge]][docs_link]

</div>

> **📖 The full sync guide — server frameworks, plugins, compatibility and more — is on [mattiapispisa.it/crdt](https://mattiapispisa.it/crdt/docs/connectors/sync).**

## Features

- 🔄 **Two modes**: a server that understands the documents, or a **relay** that only stores and forwards
- 🧩 **Plugs into your backend**: [Dart Frog](https://pub.dev/packages/crdt_socket_sync_dart_frog), [Serverpod](https://pub.dev/packages/crdt_socket_sync_serverpod), or plain `dart:io`
- 💾 **Offline first**: `CRDTReplica` opens the document, its storage and its client in the right order
- 📡 **Automatic reconnection**, with ping/pong liveness checks
- 🗜️ **History pruning**: snapshots that shorten the log; on a server that understands the documents you turn it on
- 🤝 **Version and capability handshake**: an incompatible client is refused at connect time
- 👥 **Awareness plugin**: presence and remote cursors
- 📦 **Pluggable compression**
- ➕ **…and more**: everything else is in the [documentation][docs_link]

<div align="center">
  <img width="500" alt="sync_server_multi_client" src="https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/demos/sync_server_multi_client.gif">
</div>

## Quick start

```sh
dart pub add crdt_lf crdt_socket_sync
```

A relay server, with `dart:io`. Any document id is a room:

<!-- recipe:relay-rooms/server.dart#server -->
```dart
import 'dart:io';

import 'package:crdt_socket_sync/web_socket_relay_server.dart';

/// Starts a relay server on [port]. Rooms are created on demand.
Future<WebSocketRelayServer> startRelay({int port = 8080}) async {
  // No registration: a client can join any room id.
  final server = WebSocketRelayServer(
    serverFactory: () => HttpServer.bind(InternetAddress.anyIPv4, port),
    // The default store keeps the rooms in memory: a restart loses them.
    store: InMemoryRelayStore(),
  );
  await server.start();
  return server;
}
```
<!-- /recipe -->

A Flutter client that opens the note from the device, then syncs it
(`flutter pub add crdt_lf_hive`):

<!-- recipe:offline-first-replica/open_note.dart#open -->
```dart
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:crdt_socket_sync/replica.dart';
import 'package:crdt_socket_sync/web_socket_relay_client.dart';
import 'package:flutter/foundation.dart';

/// Opens the note on this device, and syncs it through the relay at [url].
///
/// Completes once the local copy is ready, even when the relay is down.
Future<CRDTReplica> openNote(String url) async {
  final replica = await CRDTReplica.open(
    // The relay room: every peer of the note opens the same id.
    documentId: 'note',
    storage: CRDTHive.open,
    sync:
        (document) => WebSocketRelayClient(
          url: url,
          document: document,
          author: document.peerId,
        ),
    // Without it, a storage that cannot be read makes `open` throw. With it,
    // the note starts empty and in memory.
    onStorageError: (error, stack) => debugPrint('Storage error: $error'),
  );
  CRDTFugueTextHandler(replica.document, 'note');
  return replica;
}
```
<!-- /recipe -->

Complete setups, tested in CI:
[relay rooms](https://mattiapispisa.it/crdt/docs/recipes/relay-rooms),
[a central server and its clients](https://mattiapispisa.it/crdt/docs/recipes/server-client-sync),
and
[an offline-first app](https://mattiapispisa.it/crdt/docs/recipes/offline-first-replica).

## Documentation

- [Sync overview](https://mattiapispisa.it/crdt/docs/connectors/sync): the three modes, compared
- [Server frameworks](https://mattiapispisa.it/crdt/docs/connectors/sync/server-frameworks): Dart Frog and Serverpod
- [Central mode](https://mattiapispisa.it/crdt/docs/connectors/sync/central) and
  [server registry](https://mattiapispisa.it/crdt/docs/connectors/sync/server-registry)
- [Relay mode](https://mattiapispisa.it/crdt/docs/connectors/sync/relay)
- [Plugins and awareness](https://mattiapispisa.it/crdt/docs/connectors/sync/plugins),
  [connection and errors](https://mattiapispisa.it/crdt/docs/connectors/sync/connection),
  [compatibility](https://mattiapispisa.it/crdt/docs/connectors/sync/compatibility)
- [Migrations](https://mattiapispisa.it/crdt/docs/migrations): one guide for each upgrade

## Examples

- [`example/`](https://github.com/MattiaPispisa/crdt/tree/main/packages/adapters/sync/socket/example):
  a persistent (Hive-backed) server, with the awareness plugin
- [`client_example/`](https://github.com/MattiaPispisa/crdt/tree/main/packages/adapters/sync/socket/client_example):
  the Flutter client for it
- [Greyhound Markdown](https://github.com/MattiaPispisa/crdt/tree/main/apps/greyhound_markdown):
  a full relay app ([live](https://mattiapispisa.it/crdt/greyhound_markdown/))

## Roadmap

<div align="center">

[![Roadmap: done, in progress, to do][roadmap_badge]][roadmap_link]

</div>

🗺️ The [project board](https://github.com/users/MattiaPispisa/projects/1) shows what is done, what is in progress and
what comes next, for this package and the rest of the workspace. Missing something?
[Open an issue](https://github.com/MattiaPispisa/crdt/issues/new/choose): requests go on the board too.

## Apps

- [greyhound_markdown](https://github.com/MattiaPispisa/crdt/tree/main/apps/greyhound_markdown) — Real-time collaborative markdown editor built on [`crdt_lf`](https://github.com/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf), [`crdt_lf_flutter`](https://github.com/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf_flutter) and the **relay mode** of [`crdt_socket_sync`](https://github.com/MattiaPispisa/crdt/tree/main/packages/adapters/sync/socket).
- [ninja_greyhound](https://github.com/MattiaPispisa/crdt/tree/main/apps/ninja_greyhound) — Peer-to-peer collaborative markdown editor built on [`crdt_lf`](https://github.com/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf), [`crdt_lf_flutter`](https://github.com/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf_flutter) and [`crdt_webrtc_sync`](https://github.com/MattiaPispisa/crdt/tree/main/packages/adapters/sync/webrtc). No account, and no document on a server.

## Packages

Other bricks of the crdt "system" are:

- [crdt_lf](https://pub.dev/packages/crdt_lf)
- [crdt_lf_flutter](https://pub.dev/packages/crdt_lf_flutter)
- [crdt_lf_persistence](https://pub.dev/packages/crdt_lf_persistence)
- [crdt_lf_sync](https://pub.dev/packages/crdt_lf_sync)
- [hlc_dart](https://pub.dev/packages/hlc_dart)
- [crdt_lf_drift](https://pub.dev/packages/crdt_lf_drift)
- [crdt_lf_hive](https://pub.dev/packages/crdt_lf_hive)
- [crdt_lf_sqlite](https://pub.dev/packages/crdt_lf_sqlite)
- [crdt_socket_sync_dart_frog](https://pub.dev/packages/crdt_socket_sync_dart_frog)
- [crdt_socket_sync_serverpod](https://pub.dev/packages/crdt_socket_sync_serverpod)
- [crdt_webrtc_sync](https://pub.dev/packages/crdt_webrtc_sync)
- [crdt_lf_quill](https://pub.dev/packages/crdt_lf_quill)

[crdt_socket_sync_badge]: https://img.shields.io/pub/v/crdt_socket_sync.svg
[license_badge]: https://img.shields.io/badge/license-MIT-blue.svg
[codecov_badge]: https://img.shields.io/codecov/c/github/MattiaPispisa/crdt/main?flag=crdt_socket_sync&logo=codecov
[codecov_link]: https://app.codecov.io/gh/MattiaPispisa/crdt/tree/main/packages/adapters/sync/socket
[license_link]: https://opensource.org/licenses/MIT
[pub_link]: https://pub.dev/packages/crdt_socket_sync
[pub_points]: https://img.shields.io/pub/points/crdt_socket_sync
[pub_likes]: https://img.shields.io/pub/likes/crdt_socket_sync
[ci_badge]: https://img.shields.io/github/actions/workflow/status/MattiaPispisa/crdt/main.yaml
[ci_link]: https://github.com/MattiaPispisa/crdt/actions/workflows/main.yaml
[pub_publisher]: https://img.shields.io/pub/publisher/crdt_socket_sync
[pub_publisher_link]: https://pub.dev/packages?q=publisher%3Amattiapispisa.it
[docs_badge]: https://img.shields.io/badge/%F0%9F%93%96%20Read%20the%20full%20documentation-mattiapispisa.it%2Fcrdt-d04848?style=for-the-badge
[docs_link]: https://mattiapispisa.it/crdt/docs/connectors/sync
[roadmap_badge]: https://img.shields.io/badge/%F0%9F%97%BA%EF%B8%8F%20Roadmap-done%20%C2%B7%20in%20progress%20%C2%B7%20to%20do-d04848?style=for-the-badge
[roadmap_link]: https://github.com/users/MattiaPispisa/projects/1
