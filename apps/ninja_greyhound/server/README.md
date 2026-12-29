# ninja-greyhound-signaling

The signaling server of Ninja Greyhound, as a Cloudflare Worker. The peers of
a room find each other here, then they sync over WebRTC. The first peer sets
the access code of the room; the others must bring the same one.

`GET /room/:id` (WebSocket) opens a room: one Durable Object per room. An id
has 1 to 128 letters, digits, `_` or `-`.

## Run

    npm install
    npx wrangler dev        # ws://localhost:8788/room/<id>
    npm test
    npm run typecheck

If `npm install` cannot build `sharp` because a global libvips exists, use
`SHARP_IGNORE_GLOBAL_LIBVIPS=1 npm install`.

`ALLOWED_ORIGINS` in `wrangler.jsonc` lists the web origins that may connect.
Localhost and clients without an `Origin` (native apps) always pass.

## Deploy

Run these commands in this folder, after `npm install`. Sign in once with
`npx wrangler login`.

### Staging

Staging is a second Worker, `ninja-greyhound-signaling-staging`, with its own
rooms.

    npx wrangler deploy --env staging

Wrangler prints its address,
`ninja-greyhound-signaling-staging.<subdomain>.workers.dev`.

### Checks

Read the logs in a second terminal:

    npx wrangler tail --env staging

Start two clients from `../client`, in two terminals, after a
`melos bootstrap`. Replace `<subdomain>` with yours. Keep `wss://` and add no
path.

    fvm flutter run -d chrome --web-port 5001 --dart-define=NINJA_SIGNALING=wss://ninja-greyhound-signaling-staging.<subdomain>.workers.dev

    fvm flutter run -d chrome --web-port 5002 --dart-define=NINJA_SIGNALING=wss://ninja-greyhound-signaling-staging.<subdomain>.workers.dev

1. **Sync.** Create a room in the first window. Open
   `http://localhost:5002/#/room/<id>?key=<password>` in the second. Both see
   each other, and each one reads what the other writes.
2. **Sleep.** Leave the room in the second window. Wait more than one minute,
   then open the room there again. The new peer connects. The first window stays
   connected, without reconnecting.
3. **Wrong password.** Keep the first window in a new room. In the second, open
   that room with a wrong password of at least 8 characters. It is refused.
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
data.

### Delete staging

    npx wrangler delete --env staging

Keep `--env staging`: without it, the command deletes production.

## Protocol

A copy by hand of the signaling protocol of `crdt_lf_sync`. A change there must
be mirrored here. The sources, in `packages/core/crdt_lf_sync/lib/src/`:

- `peer/signaling/common/message.dart` and `protocol.dart`
- `peer/signaling/server/signaling_host.dart`
- `common/common/message.dart` and `protocol.dart`
- `common/server/client_session.dart`

Different from `SignalingHost` on purpose:

- **Access code.** The `token` of the join is required, and it must match the
  code of the peers in the room. The code lives while somebody is connected.
- **One room per connection address.** A join for another room than the one in
  the path gets `JOIN_REFUSED`.
- **Silent peers.** They are dropped after 150 seconds, and only when somebody
  joins. A timer would keep the object awake. Until then they are listed as
  peers.
- **No `PEER_BUSY`.** The runtime does not tell how much a socket still has to
  send.
- **Frame size.** A frame over 394,240 bytes gets `MESSAGE_TOO_LARGE` before
  it is read. The payload limit is the same, 64 Ki characters.
- **Whole frames only.** A fragment gets `INVALID_MESSAGE`.

## What it stores and sees

It stores nothing. The state lives with the open sockets: room id, peer id, IP
address, time of the last message and SHA-256 hash of the access code.

It sees the room ids, the peer ids, the IP addresses, the access code during
the join, and the signals, which it forwards without reading them. It logs
none of them.

## Limit on the attempts

After 10 wrong codes in a minute, a room refuses every join from that IP
address until the minute ends, even with the right code. Peers behind the same
address share the count.

It is a brake, not a guarantee. The count is in memory and per room: it restarts
when the object hibernates, after some seconds of silence. The real protection
is a strong password and the slow function the app uses to derive the code.
