# ninja_greyhound_client

The Flutter app of Ninja Greyhound, a peer-to-peer markdown editor: it
configures `greyhound_core` and starts it. The signaling Worker is in
[`../server`](../server/README.md).

Android is the only native platform that is built. The other native folders
are not verified. There is no TURN server, so some networks do not connect.

## Run

After a `melos bootstrap`, start one of the two signaling servers on port 8788:

    fvm dart run tool/signaling_server.dart   # no token needed
    npx wrangler dev                          # from ../server

Then start the app. Two tabs of one origin share a peer id, so use two ports
to try two peers:

    fvm flutter run -d chrome --web-port 5001
    fvm flutter run -d chrome --web-port 5002

For another server, add `--dart-define=NINJA_SIGNALING=wss://<host>`.

## Native icons

They come from `assets/images/ninja_greyhound_logo.png` and are committed.
After a new logo, run:

    fvm dart run flutter_launcher_icons

The web icons come from `melos bootstrap`.

## Tests

    fvm flutter test

The end-to-end test needs `npx wrangler dev` in `../server`:

    fvm flutter test --dart-define=E2E=true test/signaling_e2e_test.dart
