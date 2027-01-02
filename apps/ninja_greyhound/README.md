# Ninja Greyhound

<div align="center">
  <img height="250" alt="Ninja Greyhound logo" src="https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/ninja_greyhound_logo.png">
</div>

<div align="center">

[![Open the live demo](https://img.shields.io/badge/▶%20Open%20live%20demo-mattiapispisa.it%2Fcrdt%2Fninja_greyhound-2ea44f?style=for-the-badge&logo=flutter&logoColor=white)](https://mattiapispisa.it/crdt/ninja_greyhound/)

</div>

<!-- app-description -->
Peer-to-peer collaborative markdown editor built on
[`crdt_lf`](../../packages/core/crdt_lf),
[`crdt_lf_flutter`](../../packages/core/crdt_lf_flutter) and
[`crdt_webrtc_sync`](../../packages/adapters/sync/webrtc). No account, and no
document on a server.
<!-- /app-description -->

- [`client/`](client/) — the Flutter app, for web and Android. It gives
  [`greyhound_core`](../greyhound_core), the UI and
  logic shared with [Greyhound Markdown](../greyhound_markdown), its name,
  theme color, Hive storage and peer-to-peer client. The rooms have a password.
  It has the editor with live preview and shared cursors, the list and deletion
  of rooms, export to `.md`, `.html` or `.pdf`, the version history and six
  languages.
- [`server/`](server/README.md) — the signaling server, a Cloudflare Worker.
  The peers of a room find each other there. It stores nothing.

## Architecture

```
Client A ──ws──┐
               ├── signaling Worker GET /room/:id   (who is in the room)
Client B ──ws──┘

Client A ◄────── WebRTC data channel ──────► Client B   (document, cursors)
```

Each device keeps its own copy of the document. WebRTC encrypts the data
channels between the peers. You trust the signaling server to decide who
enters a room.

A room has a short id and a password. The app proposes a password, and you can
change it. The invite carries both, the password after the `#`. The app derives
a code from the password, and sends only that code to the signaling server.

## Before you use it

The [privacy policy](client/web/privacy.html) is published at
<https://mattiapispisa.it/crdt/ninja_greyhound/privacy.html>.

What others see:

- The peers of a room see each other's IP address.
- The signaling server sees room ids, peer ids, IP addresses and the code
  derived from the password. See
  [what it stores and sees](server/README.md#what-it-stores-and-sees).
- The STUN server (Google) sees your IP address.
- The web app downloads files of the Flutter engine from Google.
- The sample text of an empty room loads an image from
  `raw.githubusercontent.com`, so GitHub sees your IP address. To avoid it,
  turn off **Sample document** in Settings before you open an empty room.
- An image in a document is loaded from its address by the preview of each
  peer.
- Sentry receives error reports only if you turn them on. The
  [privacy policy](client/web/privacy.html) lists what they hold.

Limits:

- Two peers sync only while both are connected.
- There is no TURN server, so some networks do not connect.
- A room holds up to 8 peers.
- The document keeps its history. A peer who joins also receives the text that
  was deleted.
- Whoever has the invite can enter the room.
- The first one in an empty room sets its password. A stranger can be first:
  they see nothing of your document, and you are refused while they stay.
- Whoever knows a room id can tell whether the room is occupied.
- Open a room in **one tab per browser only**, offline too. Two tabs share a
  peer id. Online, the older tab becomes read-only. Offline, nothing warns you,
  and changes written in both tabs can get lost.

On your device:

- The password is saved in clear.
- The browser history may keep the address of an invite you opened, password
  included.
- On iOS and macOS, system backups may include the data of the app. On
  Android, backups are off.
- Deleting a room deletes the copy and the key on this device. The copies of
  the others stay.

## Platforms

| Platform | State |
| --- | --- |
| Web | Tried |
| Android | Tried on an emulator |
| iOS, macOS, Windows, Linux | Not verified |

## Run it

Set up the workspace once, from the repository root. It also generates
`client/web/`.

```sh
fvm dart pub get
fvm dart run melos bootstrap
```

Signaling server (terminal 1), on `ws://localhost:8788`, the default URL of the
client. Start one of the two:

```sh
# Cloudflare Worker: it checks the password, like the public one
cd apps/ninja_greyhound/server
npm install
npx wrangler dev

# or a local Dart server: it accepts every password
cd apps/ninja_greyhound/client
fvm dart run tool/signaling_server.dart
```

To try passwords, use `wrangler dev`. If `npm install` fails, see the
[server README](server/README.md#run).

Client (terminals 2 and 3). Two tabs of one origin share a peer id, so two
peers on one computer need two ports:

```sh
cd apps/ninja_greyhound/client
fvm flutter run -d chrome --web-port 5001
```

```sh
cd apps/ninja_greyhound/client
fvm flutter run -d chrome --web-port 5002
```

Create a room in one window. The copied invite always leads to the public
address. Locally, paste it in the field of the home page of the other window.
You can also open `http://localhost:5002/#/room/<id>?key=<password>`.

For another signaling server, add
`--dart-define=NINJA_SIGNALING=wss://<host>`.
The released apps read the address of the public server from
[`client/production.json`](client/production.json). To use it in your build, add
`--dart-define-from-file=production.json`. A release build with this file also
sends error reports to the Sentry project of the author, from users who turn
them on.

On an Android emulator or phone, forward the port of the signaling server
first. `adb` is in the `platform-tools` folder of the Android SDK.

```sh
cd apps/ninja_greyhound/client
adb reverse tcp:8788 tcp:8788
fvm flutter run -d <device id>   # the ids: fvm flutter devices
```

## Invites on Android

An invite link opens the app on Android. Android does this on its own once it
has verified the domain. For that,
`https://mattiapispisa.it/.well-known/assetlinks.json` must list the package
`it.mattiapispisa.ninjagreyhound` and the SHA-256 fingerprint of the
certificate that signs the installed app. With Play App Signing, it is the
**app signing key** of the Play Console, not the upload key. The file belongs to
the repository of the website.

A debug build has another certificate. To try an invite on an emulator, install
the app as above, then approve the domain by hand and open a link:

```sh
adb shell pm set-app-links --package it.mattiapispisa.ninjagreyhound 1 mattiapispisa.it
adb shell "am start -a android.intent.action.VIEW -d 'https://mattiapispisa.it/crdt/ninja_greyhound/#/room/<id>?key=<password>'"
```

## Icons

All the icons come from `assets/images/ninja_greyhound_logo.png`, at the
repository root. After a new logo:

```sh
fvm dart run melos bootstrap   # web icons, from the repository root

cd apps/ninja_greyhound/client
fvm dart run flutter_launcher_icons   # native icons, committed
```

## Tests

```sh
cd apps/greyhound_core
fvm flutter test   # UI and logic
```

```sh
cd apps/ninja_greyhound/client
fvm flutter test
# end-to-end: needs `npx wrangler dev`
fvm flutter test --dart-define=E2E=true test/signaling_e2e_test.dart
```

```sh
cd apps/ninja_greyhound/server
npm test
```

## Apps

- [greyhound_markdown](https://github.com/MattiaPispisa/crdt/tree/main/apps/greyhound_markdown) — Real-time collaborative markdown editor built on [`crdt_lf`](https://github.com/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf), [`crdt_lf_flutter`](https://github.com/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf_flutter) and the **relay mode** of [`crdt_socket_sync`](https://github.com/MattiaPispisa/crdt/tree/main/packages/adapters/sync/socket).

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
- [crdt_webrtc_sync](https://pub.dev/packages/crdt_webrtc_sync)
- [crdt_lf_quill](https://pub.dev/packages/crdt_lf_quill)
