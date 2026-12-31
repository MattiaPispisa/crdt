# crdt_webrtc_sync Flutter example

A shared note, synced peer to peer. A Flutter app binds one `TextField` to a
`CRDTFugueTextHandler` and syncs it with `WebRtcPeerClient`. The bar shows the
number of linked peers. The note lives in memory: it lasts while at least one
app is open.

- `lib/open_note.dart`: opens the document in a `CRDTReplica`.
- `lib/note_page.dart`: the page.
- `lib/main.dart`: runs the page, with the server at `ws://localhost:8080`.

## Run it

Start the signaling server of [`example/`](../example/):

```sh
cd ../example
dart pub get
dart run bin/server.dart
```

In a second terminal, from this folder, start the app:

```sh
flutter pub get
flutter run -d chrome --web-port 8000
```

Open <http://localhost:8000> in a second tab, and type in either one. Stop the
app with `q`, and the server with Ctrl-C.

The app uses the default RTC configuration: Google's public STUN server.

## Other platforms

Only `web/` is in the repository. To add the other platforms:

```sh
flutter create .
```

The command also adds `test/widget_test.dart`, a test of the Flutter counter
app: delete it. Then do the setup of each platform that
[`flutter_webrtc`](https://pub.dev/packages/flutter_webrtc) describes.

## Test

```sh
flutter test                    # the page alone in its room
flutter test --platform chrome  # two peers edit one note
```
