# greyhound_worker

The private code that the Cloudflare Workers of
[Greyhound Markdown](../greyhound_markdown/server/README.md) and
[Ninja Greyhound](../ninja_greyhound/server/README.md) share. A Worker is free
to host, which is why the apps have one. It is not a published adapter.

Each room is one Durable Object, which runs a session host of
[`crdt_lf_sync`](../../packages/core/crdt_lf_sync). An idle room hibernates, to
stay in the free plan: the sessions are rebuilt when it wakes up.

- `lib/greyhound_worker.dart` — the room. It runs on the VM too.
- `lib/cloudflare.dart` — the bridge to JavaScript. It runs on the web only.
- `js/` — the Durable Object, and the script that runs before the compiled Dart.
- `tool/build.sh` — compiles the Dart of a Worker to JavaScript.

## Tests

    fvm dart test
    fvm dart test -p chrome

`npm test` in the `server/` folder of each app tests the compiled Worker.
