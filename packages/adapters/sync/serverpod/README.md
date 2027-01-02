# CRDT Socket Sync — Serverpod

[![crdt_socket_sync_serverpod_badge][crdt_socket_sync_serverpod_badge]](https://pub.dev/packages/crdt_socket_sync_serverpod)
[![pub points][pub_points]][pub_link]
[![pub likes][pub_likes]][pub_link]
[![codecov][codecov_badge]][codecov_link]
[![ci_badge][ci_badge]][ci_link]
[![License: MIT][license_badge]][license_link]
[![pub publisher][pub_publisher]][pub_publisher_link]

Serve [`crdt_lf`](https://pub.dev/packages/crdt_lf) sync from a
[**Serverpod**](https://serverpod.dev) web server, in central and relay mode:
your documents stay in sync through the pod you already have.

<div align="center">

[![Read the full documentation][docs_badge]][docs_link]

</div>

> **📖 The full guide — both modes, authentication, shutdown — is on [mattiapispisa.it/crdt](https://mattiapispisa.it/crdt/docs/connectors/sync/server-frameworks).**

## Features

- 🚀 **Ready-made web routes**: `CrdtSyncRoute` (central) and `CrdtRelayRoute` (relay)
- 🔐 **Your authentication**: subclass the route and refuse before the upgrade
- 🛑 **Clean shutdown**: dispose the host in Serverpod's shutdown tasks
- 💾 **Persistent rooms**: a `PersistentServerRegistry` on Hive, SQLite or Drift
- 📱 **Plain clients**: `WebSocketClient` / `WebSocketRelayClient`, nothing Serverpod-specific
- ➕ **…and more**: everything else is in the [documentation][docs_link]

## Quick start (relay mode)

```sh
dart pub add crdt_socket_sync crdt_socket_sync_serverpod
```

<!-- recipe:serverpod-relay/bin/main.dart#server -->
```dart
import 'dart:io';

import 'package:crdt_socket_sync_serverpod/relay.dart';
import 'package:crdt_socket_sync_serverpod_relay_example/src/host.dart';
import 'package:crdt_socket_sync_serverpod_relay_example/src/server_protocol.dart';
import 'package:serverpod/serverpod.dart';

ServerConfig _serverConfig(int port) {
  return ServerConfig(
    port: port,
    publicScheme: 'http',
    publicHost: 'localhost',
    publicPort: port,
  );
}

/// Starts the relay host, serves it on `/relay` of the web server at
/// [webPort] and disposes it when the pod shuts down. The API server, at
/// [apiPort], has no endpoints in this example.
///
/// Relay mode: the server rebroadcasts opaque CRDT blobs to the other clients
/// of a room and persists them, without ever reading them. The room is the
/// document id inside the hello frame, not part of the path.
///
/// Serverpod handles `SIGINT`/`SIGTERM` itself. Its shutdown tasks run after
/// the web server has stopped, so no new client arrives while the host closes.
/// To authenticate, subclass [CrdtRelayRoute] the way `../example` does.
Future<Serverpod> startServer(
  List<String> args, {
  int webPort = 8080,
  int apiPort = 8081,
}) async {
  final pod = Serverpod(
    args,
    // Local to this example: a real project passes its own generated
    // `Protocol()` and `Endpoints()`.
    EmptyProtocol(),
    NoEndpoints(),
    config: ServerpodConfig(
      apiServer: _serverConfig(apiPort),
      webServer: _serverConfig(webPort),
    ),
  );
  pod.webServer.addRoute(CrdtRelayRoute(relayHost), '/relay');
  pod.experimental.shutdownTasks.addTask('crdt relay host', () async {
    await relayHost.dispose();
    stdout.writeln('[relay] host disposed');
  });

  await relayHost.start();
  await pod.start();
  return pod;
}
```
<!-- /recipe -->

Clients connect with `WebSocketRelayClient`, pointed at the web server's `/relay`.
Complete backends, tested in CI:
[relay](https://mattiapispisa.it/crdt/docs/recipes/serverpod-relay) and
[central server, with documents on disk](https://mattiapispisa.it/crdt/docs/recipes/serverpod-server).

## Documentation

- [Server frameworks](https://mattiapispisa.it/crdt/docs/connectors/sync/server-frameworks): both modes,
  authentication, shutdown
- [Sync overview](https://mattiapispisa.it/crdt/docs/connectors/sync): central or relay?
- Runnable servers: [`example/`](https://github.com/MattiaPispisa/crdt/tree/main/packages/adapters/sync/serverpod/example)
  (central, Hive) and
  [`relay_example/`](https://github.com/MattiaPispisa/crdt/tree/main/packages/adapters/sync/serverpod/relay_example)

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
- [crdt_socket_sync](https://pub.dev/packages/crdt_socket_sync)
- [crdt_lf_flutter](https://pub.dev/packages/crdt_lf_flutter)
- [crdt_lf_persistence](https://pub.dev/packages/crdt_lf_persistence)
- [crdt_lf_sync](https://pub.dev/packages/crdt_lf_sync)
- [hlc_dart](https://pub.dev/packages/hlc_dart)
- [crdt_lf_drift](https://pub.dev/packages/crdt_lf_drift)
- [crdt_lf_hive](https://pub.dev/packages/crdt_lf_hive)
- [crdt_lf_sqlite](https://pub.dev/packages/crdt_lf_sqlite)
- [crdt_socket_sync_dart_frog](https://pub.dev/packages/crdt_socket_sync_dart_frog)
- [crdt_webrtc_sync](https://pub.dev/packages/crdt_webrtc_sync)
- [crdt_lf_quill](https://pub.dev/packages/crdt_lf_quill)

[crdt_socket_sync_serverpod_badge]: https://img.shields.io/pub/v/crdt_socket_sync_serverpod.svg
[license_badge]: https://img.shields.io/badge/license-MIT-blue.svg
[license_link]: https://opensource.org/licenses/MIT
[codecov_badge]: https://img.shields.io/codecov/c/github/MattiaPispisa/crdt/main?flag=crdt_socket_sync_serverpod&logo=codecov
[codecov_link]: https://app.codecov.io/gh/MattiaPispisa/crdt/tree/main/packages/adapters/sync/serverpod
[pub_link]: https://pub.dev/packages/crdt_socket_sync_serverpod
[pub_points]: https://img.shields.io/pub/points/crdt_socket_sync_serverpod
[pub_likes]: https://img.shields.io/pub/likes/crdt_socket_sync_serverpod
[ci_badge]: https://img.shields.io/github/actions/workflow/status/MattiaPispisa/crdt/main.yaml
[ci_link]: https://github.com/MattiaPispisa/crdt/actions/workflows/main.yaml
[pub_publisher]: https://img.shields.io/pub/publisher/crdt_socket_sync_serverpod
[pub_publisher_link]: https://pub.dev/packages?q=publisher%3Amattiapispisa.it
[docs_badge]: https://img.shields.io/badge/%F0%9F%93%96%20Read%20the%20full%20documentation-mattiapispisa.it%2Fcrdt-d04848?style=for-the-badge
[docs_link]: https://mattiapispisa.it/crdt/docs/connectors/sync/server-frameworks
[roadmap_badge]: https://img.shields.io/badge/%F0%9F%97%BA%EF%B8%8F%20Roadmap-done%20%C2%B7%20in%20progress%20%C2%B7%20to%20do-d04848?style=for-the-badge
[roadmap_link]: https://github.com/users/MattiaPispisa/projects/1
