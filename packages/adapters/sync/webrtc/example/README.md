# crdt_webrtc_sync example

The signaling server of a peer-to-peer setup. It introduces the peers of each
document to each other. The document goes straight from one peer to the other,
over WebRTC: the server never sees it.

The client is the Flutter app in [`flutter_example/`](../flutter_example/).

- `bin/server.dart`: runs the server.
- `lib/server.dart`: starts a `WebSocketSignalingServer`, and reads the port.

## Run it

From this folder:

```sh
dart pub get
dart run bin/server.dart
```

It listens on port 8080. To change it, use `dart run bin/server.dart 9000` or
`PORT=9000`; the app expects 8080. Stop it with Ctrl-C.

## Test

```sh
dart test
```
