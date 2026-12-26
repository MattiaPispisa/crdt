# crdt_webrtc_sync example

A shared text, synced peer to peer. A browser page binds a `<textarea>` to a
`CRDTFugueTextHandler` and syncs it with `WebRtcPeerClient`. The signaling
server only introduces the peers: the text goes straight from one tab to the
other, over WebRTC.

- `bin/server.dart`: the signaling server (`WebSocketSignalingServer`).
- `lib/shared_text.dart`: the client. It opens the document in a
  `CRDTReplica` and binds it to the page.
- `web/`: the page (`index.html`, `main.dart`).

## Run it

From this folder, after `dart pub get`:

```sh
# 1. The signaling server, on port 8080 (or: dart run bin/server.dart 9000,
#    or PORT=9000; the page expects 8080).
dart run bin/server.dart

# 2. In a second terminal: build and serve the page on port 8000.
dart run build_runner serve web:8000
```

Open <http://localhost:8000> in two tabs and type in either one. The line
above the text shows the connection and the number of linked peers. Stop
both with Ctrl-C.

The page uses the default RTC configuration: Google's public STUN server.
Two tabs see each other's edits only while both are open: no server keeps
the text.

## Test

```sh
dart test                # the server, in the VM
dart test -p chrome      # two pages in one browser converge
```
