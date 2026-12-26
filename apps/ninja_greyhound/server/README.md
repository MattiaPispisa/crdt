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
    npx wrangler deploy

If `npm install` cannot build `sharp` because a global libvips exists, use
`SHARP_IGNORE_GLOBAL_LIBVIPS=1 npm install`.

`ALLOWED_ORIGINS` in `wrangler.jsonc` lists the web origins that may connect.
Localhost and clients without an `Origin` (native apps) always pass.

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
