# ninja_greyhound_client

The Flutter app of Ninja Greyhound: it configures `greyhound_core` and starts
it.

How to run it, the platforms, the icons and what is private are in the
[app README](../README.md). The signaling Worker is in
[`../server`](../server/README.md).

## Store listing

The texts and the images of the Google Play page are in
[`store/google_play`](store/google_play), one folder per language.

## Tests

    fvm flutter test

The end-to-end test needs `npx wrangler dev` in `../server`:

    fvm flutter test --dart-define=E2E=true test/signaling_e2e_test.dart
