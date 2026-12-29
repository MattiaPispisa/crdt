# greyhound-markdown-server

The relay server of Greyhound Markdown, as a Cloudflare Worker. It stores the
changes of each room and sends them to the other clients.

It is written in Dart and compiled to JavaScript. It runs `RelaySessionHost` of
[`crdt_lf_sync`](../../../packages/core/crdt_lf_sync), one Durable Object per
room, on [`greyhound_worker`](../../greyhound_worker/README.md). The messages
are the [relay protocol](https://mattiapispisa.it/crdt/docs/connectors/sync/relay-protocol).

`GET /room/:id` (WebSocket) opens a room. An id has 1 to 128 letters, digits,
`_` or `-`.

What it adds to the host:

- **Storage.** The change log and the last snapshot of a room are kept in the
  storage of its Durable Object. Presence is kept with the open sockets only.
- **Large rooms.** A message of up to 32 MiB can wait to be sent, so a client
  that takes no fragments can open a large room.
- **Silent clients.** They are dropped after 150 seconds, and only when another
  client joins. A timer would keep the object awake.
- **Logs.** An error is logged with a fixed category: no message of the error,
  and no room id.

`ALLOWED_ORIGINS` in `wrangler.jsonc` lists the web origins that may connect.
Localhost and clients without an `Origin` always pass.

## Run

Set up the workspace once, from the repository root: `wrangler` compiles the
Dart code.

    fvm dart pub get
    fvm dart run melos bootstrap

Then, in this folder:

    npm install
    npx wrangler dev        # ws://localhost:8787
    npm test
    npm run typecheck

If `npm install` cannot build `sharp` because a global libvips exists, use
`SHARP_IGNORE_GLOBAL_LIBVIPS=1 npm install`.

## Deploy

Run these commands in this folder, after `npm install`. Sign in once with
`npx wrangler login`.

### Staging

Staging is a second Worker, `greyhound-markdown-server-staging`, with its own
rooms.

    npx wrangler deploy --env staging

Wrangler prints its address,
`greyhound-markdown-server-staging.<subdomain>.workers.dev`.

### Checks

Read the logs in a second terminal:

    npx wrangler tail --env staging

Start two clients from `../client`, in two terminals, after a
`melos bootstrap`. Replace `<subdomain>` with yours. Keep `wss://` and add no
path.

    fvm flutter run -d chrome --web-port 5001 --dart-define=GREYHOUND_WS=wss://greyhound-markdown-server-staging.<subdomain>.workers.dev

    fvm flutter run -d chrome --web-port 5002 --dart-define=GREYHOUND_WS=wss://greyhound-markdown-server-staging.<subdomain>.workers.dev

Each client keeps a copy of its rooms. So, to test what the server stored:

- **Forget the room:** close it, then delete it from the device (in the list of
  rooms).
- **Read it again:** open `http://localhost:5001/#/room/<id>`.

1. **Sync.** Open one room in both clients. Both see each other, and each one
   reads what the other writes.
2. **Sleep.** Wait more than one minute without writing. Then write in one
   client. The text arrives in the other, without reconnecting.
3. **Storage.** Close the room in both clients. In the first, forget it and
   read it again. The text is there.
4. **Duration and errors.** Leave a room open and idle for some minutes. In the
   Cloudflare dashboard, open the Durable Object of the staging Worker. Its
   active duration grows much less than the time that passed. The dashboard and
   `wrangler tail` show no errors.

### Production

    npx wrangler deploy

Wrangler warns that several environments exist. Without `--env`, it uses
production.

### Go back

    npx wrangler rollback               # production
    npx wrangler rollback --env staging

It goes back to the previous version. To choose an older one, pass its id from
`npx wrangler deployments list`. A rollback brings back the code, not the
data: what the rooms stored stays as it is.

### Delete staging

    npx wrangler delete --env staging

Keep `--env staging`: without it, the command deletes production.
