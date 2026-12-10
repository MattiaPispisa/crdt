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

> **📖 The full guide — setup, privacy, room access, STUN and TURN, limits — is on [mattiapispisa.it/crdt](https://mattiapispisa.it/crdt/docs/connectors/sync/peer-to-peer).**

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
dart pub add crdt_lf crdt_webrtc_sync dart_webrtc web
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

A browser page that syncs a text with the other peers of its room:

<!-- recipe:peer-to-peer-text/lib/shared_text.dart#imports,open -->
```dart
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:dart_webrtc/dart_webrtc.dart' show createPeerConnection;
import 'package:web/web.dart';

/// Opens [documentId] in memory, syncs it peer to peer through the signaling
/// server at [url], and binds its text to [textarea]. [status] shows the
/// connection and the number of linked peers.
Future<CRDTReplica<WebRtcPeerClient>> openSharedText({
  required String url,
  required String documentId,
  required HTMLTextAreaElement textarea,
  required HTMLElement status,
  Map<String, dynamic> configuration = WebRtcPeerConnector.defaultConfiguration,
}) async {
  final replica = await CRDTReplica.open(
    documentId: documentId,
    sync:
        (document) => WebRtcPeerClient(
          url: url,
          document: document,
          createPeerConnection: createPeerConnection,
          configuration: configuration,
        ),
  );
  final client = replica.client!;
  final text = CRDTFugueTextHandler(replica.document, 'text');

  textarea.onInput.listen((_) {
    if (!replica.isClosed) {
      replica.document.runInTransaction(() => text.change(textarea.value));
    }
  });
  replica.document.updates.listen((_) => _show(textarea, text.value));

  void showStatus() {
    status.textContent =
        '${client.connectionStatusValue.name}, '
        '${client.peersValue.length} peer(s) linked';
  }

  showStatus();
  client.connectionStatus.listen((_) => showStatus());
  client.peers.listen((_) => showStatus());
  return replica;
}
```
<!-- /recipe -->

The complete example, tested in CI:
[a shared text, peer to peer](https://mattiapispisa.it/crdt/docs/recipes/peer-to-peer-text).

## Documentation

- [Peer-to-peer](https://mattiapispisa.it/crdt/docs/connectors/sync/peer-to-peer): setup, and what to know
- [Open a replica](https://mattiapispisa.it/crdt/docs/connectors/replica): the document, its storage and its client together
- [Sync overview](https://mattiapispisa.it/crdt/docs/connectors/sync): server–client, relay and peer-to-peer

## Example

- [`example/`](https://github.com/MattiaPispisa/crdt/tree/main/packages/adapters/sync/webrtc/example):
  the signaling server and a pure-Dart web page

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
