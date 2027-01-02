# CRDT WebRTC Sync

[![crdt_webrtc_sync_badge][crdt_webrtc_sync_badge]](https://pub.dev/packages/crdt_webrtc_sync)
[![pub points][pub_points]][pub_link]
[![pub likes][pub_likes]][pub_link]
[![codecov][codecov_badge]][codecov_link]
[![ci_badge][ci_badge]][ci_link]
[![License: MIT][license_badge]][license_link]
[![pub publisher][pub_publisher]][pub_publisher_link]

**Peer-to-peer sync for [`crdt_lf`](https://pub.dev/packages/crdt_lf)
documents, over WebRTC.** The peers talk to each other directly: no server
keeps or forwards the data, so it stays on the devices. A small signaling
server only introduces the peers. It is built on
[`crdt_lf_sync`](https://pub.dev/packages/crdt_lf_sync).

<div align="center">

[![Read the full documentation][docs_badge]][docs_link]

</div>

> **📖 The full guide — setup, room access, STUN and TURN — is on [mattiapispisa.it/crdt](https://mattiapispisa.it/crdt/docs/connectors/sync/peer-to-peer).**

## Features

- 🔒 **The data stays on the devices**: the signaling server sees room names, peer ids and IP addresses, never the document
- 🚀 **Ready to use**: `WebRtcPeerClient` needs the signaling URL, the document and `createPeerConnection`; `WebSocketSignalingServer` needs a port
- 💾 **Offline first**: open it in a `CRDTReplica`, with any storage adapter
- 🌐 **Pure Dart**: `dart_webrtc` in the browser, `flutter_webrtc` in a Flutter app
- 🔐 **Room access**: an `authorize` callback on the server, and a room size limit
- 📦 **Large messages** are split and joined back, with backpressure on the data channel
- ➕ **…and more**: everything else is in the [documentation][docs_link]

## Quick start

```sh
flutter pub add crdt_lf crdt_lf_flutter crdt_webrtc_sync flutter_webrtc
```

The signaling server, with `dart:io`. Any document id is a room:

<!-- recipe:peer-to-peer-text/lib/server.dart#imports,server -->
```dart
import 'package:crdt_webrtc_sync/signaling_server.dart';

/// The default port of the signaling server.
const defaultPort = 8080;

/// Starts a signaling server on [port]: it introduces the peers of each
/// document to each other, and never sees the document.
Future<WebSocketSignalingServer> startServer({int port = defaultPort}) async {
  final server = WebSocketSignalingServer(port: port);
  if (!await server.start()) {
    throw StateError('[startServer] cannot listen on port $port');
  }
  return server;
}
```
<!-- /recipe -->

The client, in a Flutter app. It syncs a note with the other peers of its room:

<!-- recipe:peer-to-peer-text/lib/open_note.dart#open -->
```dart
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show createPeerConnection;

/// Opens the note in memory, and syncs it with the peers that the signaling
/// server at [url] introduces.
///
/// [configuration] is the RTC configuration of each link: the STUN and TURN
/// servers.
Future<CRDTReplica<WebRtcPeerClient>> openNote(
  String url, {
  Map<String, dynamic> configuration = WebRtcPeerConnector.defaultConfiguration,
}) async {
  final replica = await CRDTReplica.open(
    documentId: 'note',
    sync:
        (document) => WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: createPeerConnection,
          configuration: configuration,
        ),
  );
  CRDTFugueTextHandler(replica.document, 'note');
  return replica;
}
```
<!-- /recipe -->

The complete example, tested in CI:
[a shared text, peer to peer](https://mattiapispisa.it/crdt/docs/recipes/peer-to-peer-text).

## Documentation

- [Peer-to-peer](https://mattiapispisa.it/crdt/docs/connectors/sync/peer-to-peer): setup, and what to know
- [Open a replica](https://mattiapispisa.it/crdt/docs/connectors/replica): the document, its storage and its client together
- [Sync overview](https://mattiapispisa.it/crdt/docs/connectors/sync): central, relay and peer-to-peer

## Examples

- [`example/`](https://github.com/MattiaPispisa/crdt/tree/main/packages/adapters/sync/webrtc/example):
  the signaling server
- [`flutter_example/`](https://github.com/MattiaPispisa/crdt/tree/main/packages/adapters/sync/webrtc/flutter_example):
  a Flutter app that edits one note with the other peers
- [Ninja Greyhound](https://github.com/MattiaPispisa/crdt/tree/main/apps/ninja_greyhound):
  a full peer-to-peer markdown editor, with rooms that have a password
  ([live](https://mattiapispisa.it/crdt/ninja_greyhound/))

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
- [crdt_socket_sync_serverpod](https://pub.dev/packages/crdt_socket_sync_serverpod)
- [crdt_lf_quill](https://pub.dev/packages/crdt_lf_quill)

[crdt_webrtc_sync_badge]: https://img.shields.io/pub/v/crdt_webrtc_sync.svg
[license_badge]: https://img.shields.io/badge/license-MIT-blue.svg
[license_link]: https://opensource.org/licenses/MIT
[codecov_badge]: https://img.shields.io/codecov/c/github/MattiaPispisa/crdt/main?flag=crdt_webrtc_sync&logo=codecov
[codecov_link]: https://app.codecov.io/gh/MattiaPispisa/crdt/tree/main/packages/adapters/sync/webrtc
[pub_link]: https://pub.dev/packages/crdt_webrtc_sync
[pub_points]: https://img.shields.io/pub/points/crdt_webrtc_sync
[pub_likes]: https://img.shields.io/pub/likes/crdt_webrtc_sync
[ci_badge]: https://img.shields.io/github/actions/workflow/status/MattiaPispisa/crdt/main.yaml
[ci_link]: https://github.com/MattiaPispisa/crdt/actions/workflows/main.yaml
[pub_publisher]: https://img.shields.io/pub/publisher/crdt_webrtc_sync
[pub_publisher_link]: https://pub.dev/packages?q=publisher%3Amattiapispisa.it
[docs_badge]: https://img.shields.io/badge/%F0%9F%93%96%20Read%20the%20full%20documentation-mattiapispisa.it%2Fcrdt-d04848?style=for-the-badge
[docs_link]: https://mattiapispisa.it/crdt/docs/connectors/sync/peer-to-peer
[roadmap_badge]: https://img.shields.io/badge/%F0%9F%97%BA%EF%B8%8F%20Roadmap-done%20%C2%B7%20in%20progress%20%C2%B7%20to%20do-d04848?style=for-the-badge
[roadmap_link]: https://github.com/users/MattiaPispisa/projects/1
