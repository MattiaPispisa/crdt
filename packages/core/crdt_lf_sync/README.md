# CRDT LF Sync

[![crdt_lf_sync_badge][crdt_lf_sync_badge]](https://pub.dev/packages/crdt_lf_sync)
[![pub points][pub_points]][pub_link]
[![pub likes][pub_likes]][pub_link]
[![codecov][codecov_badge]][codecov_link]
[![ci_badge][ci_badge]][ci_link]
[![License: MIT][license_badge]][license_link]
[![pub publisher][pub_publisher]][pub_publisher_link]

**Sync for [`crdt_lf`](https://pub.dev/packages/crdt_lf) documents, on the
transport you choose.** The sync protocol, its three modes, its plugins and
its session hosts: you add the connection.

An app installs a ready-to-use package:
[`crdt_socket_sync`](https://pub.dev/packages/crdt_socket_sync),
[`crdt_webrtc_sync`](https://pub.dev/packages/crdt_webrtc_sync),
[`crdt_socket_sync_dart_frog`](https://pub.dev/packages/crdt_socket_sync_dart_frog) or
[`crdt_socket_sync_serverpod`](https://pub.dev/packages/crdt_socket_sync_serverpod).

<div align="center">

[![Read the full documentation][docs_badge]][docs_link]

</div>

> **📖 How the sync layer works is on [mattiapispisa.it/crdt](https://mattiapispisa.it/crdt/docs/deep-dive/sync-architecture).**

## Who it is for

- **You sync over WebSocket?** Use [`crdt_socket_sync`](https://pub.dev/packages/crdt_socket_sync):
  it holds the implementations that depend on a socket, and re-exports the
  libraries of this package it implements (central_client, central_server,
  relay_client, relay_server, replica) as `client`, `server`, `relay_client`,
  `relay_server` and `replica`.
- **You sync peer to peer?** Use [`crdt_webrtc_sync`](https://pub.dev/packages/crdt_webrtc_sync):
  WebRTC, with a signaling server.
- **You sync over something else** (an isolate port, the sockets of your
  framework), or you write a transport adapter? Use this package.

## Features

- 🔌 **Any transport**: a connection is four members (`TransportConnection`), a client opens it with one method (`TransportConnector`)
- 🔄 **With a server**: a server that understands the documents (`CentralSessionHost` + `TransportCentralClient`), or a **relay** that only stores and forwards (`RelaySessionHost` + `TransportRelayClient`)
- 🤝 **Peer to peer**: `TransportPeerClient` links the peers of a room, met through a `SignalingHost`, over a `PeerConnector` of your own
- 🌐 **Pure Dart**: runs on the VM and on the web
- 💾 **Offline first**: `CRDTReplica` opens the document, its storage and its client in the right order
- 📡 **Automatic reconnection**, with ping/pong liveness checks
- 👥 **Plugins**: awareness (presence and remote cursors), or your own
- ➕ **…and more**: everything else is in the [documentation][docs_link]

## Documentation

- [Sync architecture](https://mattiapispisa.it/crdt/docs/deep-dive/sync-architecture): the parts, and how a
  connection starts and comes back
- [Sync overview](https://mattiapispisa.it/crdt/docs/connectors/sync): central, relay and peer-to-peer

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
- [hlc_dart](https://pub.dev/packages/hlc_dart)
- [crdt_lf_drift](https://pub.dev/packages/crdt_lf_drift)
- [crdt_lf_hive](https://pub.dev/packages/crdt_lf_hive)
- [crdt_lf_sqlite](https://pub.dev/packages/crdt_lf_sqlite)
- [crdt_socket_sync_dart_frog](https://pub.dev/packages/crdt_socket_sync_dart_frog)
- [crdt_socket_sync_serverpod](https://pub.dev/packages/crdt_socket_sync_serverpod)
- [crdt_webrtc_sync](https://pub.dev/packages/crdt_webrtc_sync)
- [crdt_lf_quill](https://pub.dev/packages/crdt_lf_quill)

[crdt_lf_sync_badge]: https://img.shields.io/pub/v/crdt_lf_sync.svg
[license_badge]: https://img.shields.io/badge/license-MIT-blue.svg
[license_link]: https://opensource.org/licenses/MIT
[codecov_badge]: https://img.shields.io/codecov/c/github/MattiaPispisa/crdt/main?flag=crdt_lf_sync&logo=codecov
[codecov_link]: https://app.codecov.io/gh/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf_sync
[pub_link]: https://pub.dev/packages/crdt_lf_sync
[pub_points]: https://img.shields.io/pub/points/crdt_lf_sync
[pub_likes]: https://img.shields.io/pub/likes/crdt_lf_sync
[ci_badge]: https://img.shields.io/github/actions/workflow/status/MattiaPispisa/crdt/main.yaml
[ci_link]: https://github.com/MattiaPispisa/crdt/actions/workflows/main.yaml
[pub_publisher]: https://img.shields.io/pub/publisher/crdt_lf_sync
[pub_publisher_link]: https://pub.dev/packages?q=publisher%3Amattiapispisa.it
[docs_badge]: https://img.shields.io/badge/%F0%9F%93%96%20Read%20the%20full%20documentation-mattiapispisa.it%2Fcrdt-d04848?style=for-the-badge
[docs_link]: https://mattiapispisa.it/crdt/docs/deep-dive/sync-architecture
[roadmap_badge]: https://img.shields.io/badge/%F0%9F%97%BA%EF%B8%8F%20Roadmap-done%20%C2%B7%20in%20progress%20%C2%B7%20to%20do-d04848?style=for-the-badge
[roadmap_link]: https://github.com/users/MattiaPispisa/projects/1
