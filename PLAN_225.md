# Plan — issue 225: peer-to-peer sync

Branch `issues/225`, created from `epic/sync` (d858199f, the 153 split). No
worktree: work in the main checkout. The PR targets `epic/sync`; the user
opens it.

## Goal

A third sync mode, next to server–client and relay: peers that talk as
equals, with no server that holds or forwards the data. **The data lives only
on the devices.** Two peers see each other's edits only when they are online
at the same time. The goal of this mode is privacy.

- `crdt_lf_sync` stays transport-free: it gets the symmetric peer session,
  the peer client, the signaling interface and a transport-free signaling
  host.
- A new pure-Dart package, `crdt_webrtc_sync`, implements it on WebRTC and
  holds every concrete dependency (`webrtc_interface`, `web_socket_channel`,
  `dart:io` for the signaling server).
- Before the P2P work, a separate phase solves large messages for **every**
  sync mode (an image today closes the connection).
- Greyhound Markdown does not change, but it must be **possible** to make it
  peer-to-peer (criteria in step 20).

## Principles (apply to every step)

- **Turnkey.** Users use the adapters (`crdt_socket_sync`,
  `crdt_webrtc_sync`, the server adapters), never `crdt_lf_sync` directly.
  `crdt_lf_sync` is our transport-free base for writing adapters. So:
  - `crdt_webrtc_sync` gives a ready setup: a client and a signaling server
    that work with the fewest parameters and good defaults.
  - The `crdt_lf_sync` API (peer link, `TransportPeerClient`, signaling
    interface and host) is for adapter authors: compact dartdoc, no docs
    pages of its own.
- **Docs by use case.** A page tells how to set something up and what the
  user must know to use it well. No protocol or implementation details on
  the site unless a deep-dive page needs them. The P2P page shows the setup
  with `crdt_webrtc_sync` only.

## Decisions (final)

| # | Topic | Decision |
| --- | --- | --- |
| D1 | WebRTC library | `crdt_webrtc_sync` depends on `webrtc_interface` only (pure Dart, no deps). The app passes `createPeerConnection`: from `dart_webrtc` (browser, pure Dart) or `flutter_webrtc` (Flutter, re-exports the same interface, `lib/flutter_webrtc.dart:3`). `dart_webrtc` is a dev dependency (tests) and the example's dependency. No Flutter anywhere in the package. A Dart VM peer (`webrtc_dart`) is a follow-up. |
| D2 | Signaling split | In `crdt_lf_sync`: the `SignalingChannel` interface, the signaling protocol, a transport-free client over a `TransportConnector`, and a transport-free `SignalingHost` (`acceptConnection(TransportConnection)`, like the session hosts). In `crdt_webrtc_sync`, and only there: the WebSocket connector (`web_socket_channel`) and a `dart:io` signaling server, in its own library. `crdt_socket_sync` is not touched for signaling. |
| D3 | Room rules | Room = `documentId`. `maxPeers` per room, default 8: the next join is refused. Optional `authorize(room, peerId, token)` callback on the host. |
| D4 | Topology | One link per remote peer, at most. No forwarding: local changes go to the direct links only. The `ping` carries the version vector; a peer that receives a ping from a peer that is behind sends it the missing changes (anti-entropy, one `pingInterval`). Between two peers the one with the lower `PeerId` dials (offers); the other accepts. |
| D5 | Peer protocol | Message codes `40–59`. `peerHello` (protocol version, `documentId`, author, version vector, capabilities, fragment support) and `peerState` (optional snapshot + changes). Single changes as today. Both sides send `peerHello`, both check the capabilities of the other. `ping` / `pong` / `error` are the shared ones. |
| D6 | Incompatibility | Per link. The peer that cannot read the other's document sets `incompatibility` on itself (it must update); the other closes only that link. Compatible peers are never blocked. |
| D7 | Same `PeerId` | A `peerHello` whose author equals the node's own `PeerId` is refused with a dedicated error code. |
| D8 | One document | One peer client = one document. Links carry only that document. No multiplexing. |
| D9 | Status | Joined the signaling room = `connected`, also when alone. The linked peers are on a separate stream. |
| D10 | Snapshots | No pruning in P2P. A peer sends its snapshot only when the other lacks changes it already pruned; the receiver imports with `merge: true`. A `ConcurrentSnapshotException` becomes a clear `SyncFault` on that link. The docs say: do not use `compactAfter` with P2P. |
| D11 | Plugins | The peer client takes no plugins in v1 (awareness keys its state on a server `sessionId`). |
| D12 | ICE / privacy | The whole RTC configuration map is a parameter; default: Google public STUN (`stun:stun.l.google.com:19302`). The docs say what each party sees: signaling = room name, peer ids, IPs; STUN = IP; data = only the peers, encrypted by WebRTC (DTLS). An app that hides IPs sets its own TURN and `iceTransportPolicy: 'relay'`. |
| D13 | Backpressure | The DataChannel connection waits on `bufferedAmount` before sending more. The thresholds are parameters with defaults (from the spike). |
| D14 | Replica (breaking) | New `CRDTSyncClient` interface (what a replica and a UI need: `document`, `connectionStatusValue`, `connectionStatus`, `faults`, `lastFault`, `incompatibility`, `connect`, `disconnect`, `dispose`). `CRDTSocketClient implements CRDTSyncClient`. `TransportPeerClient implements CRDTSyncClient` (not a `CRDTSocketClient`). `CRDTReplica<C extends CRDTSyncClient>`, `open<C>(... C Function(CRDTDocument)? sync)`, `final C? client`. Breaking: code that writes `CRDTReplica` without a type argument and reads a socket-only member. Migration pages. |
| D15 | Re-export | `crdt_socket_sync` does **not** re-export the peer or signaling libraries. The rule becomes: "`crdt_socket_sync` holds the implementations that depend on a socket, and re-exports the `crdt_lf_sync` libraries it implements (client, server, relay_client, relay_server, replica)". Fix it in the docs and in the `CLAUDE.md` files. |
| D16 | Layout | Transports move out of `core/`: `packages/adapters/sync/socket` (`crdt_socket_sync`, moved), `packages/adapters/sync/webrtc` (`crdt_webrtc_sync`, new), next to `dart_frog/` and `serverpod/`. Pub names do not change. |
| D17 | Large messages (phase A) | In `common` of `crdt_lf_sync`, for every mode. After codec + compression, a frame larger than `maxFrameSize` is split into fragments; the receiver joins them and decodes the whole frame. Fragments enter the outbound queue one at a time (each waits for the previous send), so a message larger than `maxBufferSize` passes, and the queue still protects from a slow consumer. Each side declares fragment support in its first message (`handshakeRequest` / `handshakeResponse`, `relayHello` / `welcome`, `peerHello`); a side fragments only toward a peer that declared it, otherwise it behaves as today. The TypeScript Worker of Greyhound stays as is (follow-up). |
| D18 | Versions | `crdt_lf_sync` 0.2.0, `crdt_socket_sync` 0.11.0, `crdt_webrtc_sync` 0.1.0, patch of `crdt_socket_sync_serverpod` / `crdt_socket_sync_dart_frog` only if phase A or D14 touches them. CHANGELOG dates `--`, issue 225 link at the end of each bullet. Never run `update_references`. |
| D19 | Example + recipe | Like Dart Frog / Serverpod: `crdt_webrtc_sync/example/` is a working example (signaling server + pure-Dart web client on `dart_webrtc`) with its own test. A manifest `packages/_internal/crdt_lf_recipes/recipes/<id>.yaml` points at its files and at its test (see `recipes/dart_frog_relay.yaml`). |
| D20 | Docs | Use-case oriented, short (see "Principles"). New `connectors/sync/peer-to-peer.mdx`: how to set up P2P with `crdt_webrtc_sync` (start the signaling server, open the client in a replica, run two tabs), through the recipe, plus the few things a user must know: data only on devices (both online to sync), do not use `compactAfter`, room limit, what the signaling server sees and that v1 trusts it, `authorize` and unguessable document ids, how to set an own STUN/TURN. No page about the signaling protocol or the `crdt_lf_sync` peer API. Third mode in `connectors/sync/index.mdx` (one table row, one link). "Large messages": a short paragraph in `connection.mdx` (big messages now pass; the parameters). The new optional fields in `relay-protocol.mdx`, because that page is the contract for other runtimes. Replica page for D14 (short). `packages.mdx` + graph. Migration pages `migrations/crdt_socket_sync/v0-11.mdx` and `migrations/crdt_lf_sync/v0-2.mdx` (breaking D14). READMEs: `crdt_webrtc_sync` (short, quick start from the recipe), `crdt_socket_sync` (D15 wording). Recipe page. |
| D21 | Benchmarks | None. |
| D22 | Follow-ups (listed, not opened) | Coordinated pruning between peers (first); P2P awareness; peer authentication with a shared room key (first security follow-up, R4); signaling on Dart Frog / Serverpod / Cloudflare Worker (the Worker one also writes the signaling contract for other runtimes); Dart VM peer with `webrtc_dart`; fragments in the Greyhound TypeScript Worker. |

### Decided while re-checking the plan (confirmed by the user, 2026-12-07)

| # | Topic | Decision |
| --- | --- | --- |
| R1 | Default frame size | `maxFrameSize` has a non-null default for **every** transport (WebSocket too), otherwise images keep failing on WebSocket. The value comes from the spike (target: 64 KiB). Messages under it take today's path. A reassembly cap `maxMessageSize` (default 64 MiB) drops a message that grows past it: a peer cannot fill the memory. |
| R2 | Liveness | An incoming fragment counts as a sign of life, so a long transfer does not trip the pong timeout. Fragments carry a message id, so a ping or a small message can go between two fragments of a large one. |
| R3 | Signaling codes | Signaling messages use codes `60–79` (core `0–19`, relay `20–39`, peer `40–59`, plugins `100+`). |
| R4 | Room access | Anyone who knows the `documentId` and reaches the signaling server joins the room and gets the data, and v1 trusts the signaling server. v1: the host's `authorize(room, peerId, token)` callback, plus an extension point in the peer link: a `PeerAuthenticator` interface in `crdt_lf_sync`, run during the `peerHello` exchange, no-op by default. Its data travels in an optional `peerHello` field, so a shared-key authenticator can be added later with no protocol break. The shared-key authenticator (key never sent to the server, proof bound to the connection) is the first security follow-up. |
| R5 | Greyhound cursors | A P2P Greyhound would sync text but have no shared cursors until the P2P awareness follow-up. |
| R6 | CI check of real WebRTC | CI runs only on `pull_request` and on push to `main`. The check of decision 25a needs a **draft PR** `issues/225 → epic/sync`: the orchestrator asks the user before opening it. |
| R7 | WebSocket connector | `crdt_webrtc_sync` has its own small WebSocket `TransportConnector` (on `web_socket_channel`) for signaling. It does not depend on `crdt_socket_sync`. |
| R8 | Libraries | `crdt_lf_sync` gains `lib/peer.dart`, `lib/signaling.dart` (interface + transport-free client), `lib/signaling_server.dart` (host). Modules `lib/src/signaling/` (imports `common`) and `lib/src/peer/` (imports `common`, `signaling`): two new rows in `test/module_boundaries_test.dart`; the new libraries in `test/barrel_portability_test.dart`. |
| R9 | "Confirm" between steps | The orchestrator confirms a step by re-running its tests itself. The user is asked only at the checkpoints below. |

## Rules for every step

- Read the root `CLAUDE.md` and the `CLAUDE.md` of every package you touch
  before you edit it. Read the docs page of what you touch.
- Run Dart, Flutter and melos through fvm. Melos scripts with
  `packageFilters` need `MELOS_PACKAGES=… … --no-select`.
- Chrome tests under `caffeinate -d -i` (they fail with the display off).
- Code first. Keep `dart analyze` clean during the work with a one-line
  dartdoc where `public_member_api_docs` needs it; the full docs pass is a
  step of its own (5 and 19), with the `writing-dartdoc` and
  `writing-comments` skills loaded first.
- New behavior needs new tests; a test that only repeats existing coverage
  is noise. `test/` mirrors `lib/` one file to one file.
- Error and assert texts start with a fixed `[ClassName]`, never
  `runtimeType`.
- No new third-party dependency in the `lib/` of `crdt_lf_sync`.
- Never run `update_references`, `melos publish`, `fix_apply`, benchmarks.
  Never push, never open a PR, never open issues without the user's OK.
- At the end of the step: append one row to the "Log" below (what was done,
  commands run and their output in short, open points), then stop. Do not
  commit: the orchestrator commits.

## Steps

Each step lists: what to do, the tests that prove it, the commit message.

### Phase 0 — layout and spike

**Step 0 — Plan.** Orchestrator only: commit this file.
Commit: `docs: plan for issue 225 (peer-to-peer sync)`.

**Step 1 — Move `crdt_socket_sync` to `packages/adapters/sync/socket`.**
`git mv packages/core/crdt_socket_sync packages/adapters/sync/socket`. Then
update every reference: `git grep -n "core/crdt_socket_sync"` must return
only CHANGELOG entries of released versions (old tags use the old path, same
rule as the refactor `fb552c8`). Known places (35 files today): `pubspec.yaml`
(`repository:`, `homepage:`) of the package, `.github/workflows/main.yaml`
(paths filter + job `working_directory`), `.github/codecov.yml`,
`.github/dependabot.yml`, `.vscode/launch.json`, root `README.md`, the
package READMEs (`example/`, `client_example/`), docs pages with GitHub links
(`connectors/sync/*.mdx`, `connectors/persistence/adapters.mdx`), the header of
`apps/greyhound_markdown/server/src/protocol.ts`, `scripts/` (grep), the
issue templates (grep). Re-run `fvm dart run melos bootstrap`: it rewrites
`pubspec_overrides.yaml` and lockfiles; commit them. The `CLAUDE.md` files are
gitignored: update them in place (root, the moved package, `crdt_lf_sync`,
dart_frog, serverpod, greyhound) and the skills that name the path (grep
`.claude/`). Also check relative `path:` dependencies inside the moved
package and its examples (`../../_internal/…` depth changes).
Tests: `crdt_socket_sync` VM + chrome, its `example/` and `client_example/`,
dart_frog and serverpod packages + their examples, `crdt_lf_recipes`,
greyhound client + Dart servers. `melos list` shows the package. `melos run
analyze` and `format` clean.
Commit: `refactor: move crdt_socket_sync to packages/adapters/sync/socket (#225)`.

**Step 2 — WebRTC spike (local, outside the repo).** In a scratch folder
under `/tmp`: a pure-Dart package with `webrtc_interface` + `dart_webrtc`, a
`dart test -p chrome` test that opens two `RTCPeerConnection`s in one page,
exchanges offer / answer / ICE in memory, opens a reliable ordered
DataChannel, and sends binary messages both ways. Measure and write in the
Log: the largest single message that arrives intact (16 KiB, 64 KiB,
256 KiB, 1 MiB, 4 MiB); how `bufferedAmount` and `onBufferedAmountLow`
behave when sending 10 MiB in a loop; whether the connection works on this
Mac with the default mDNS candidates; how to close both sides cleanly. No
commit (only the Log row; the orchestrator commits the plan).
Commit: `docs: issue 225 spike results`.

### Phase A — large messages, every mode

Base commit of the phase: record it in the Log at the start of step 3.

**Step 3 — Fragmenter and reassembler.** In `crdt_lf_sync/lib/src/common/`:
a fragment frame (core message type, next free code in `0–19`), a component
that splits an encoded frame into fragments of `maxFrameSize` and one that
joins them back (per message id, R2), with the `maxMessageSize` cap (R1).
`Protocol.maxFrameSize` and `Protocol.maxMessageSize` defaults (R1, value from
the spike). Unit tests only.
Commit: `feat(crdt_lf_sync): fragment frames larger than maxFrameSize (#225)`.

**Step 4 — Wire fragments into every mode.** Negotiation fields in
`handshakeRequest` / `handshakeResponse` and `relayHello` / `welcome`
(optional, absent = no support; old peers keep working). Use the components
in `ConnectionLifecycle` (both clients) and in `ClientSession` (both hosts).
The outbound queue takes the fragments one at a time (D17). Incoming fragments
count as liveness (R2). New parameters on `TransportClient`,
`TransportRelayClient`, the hosts, and forwarded by the WebSocket clients and
servers of `crdt_socket_sync` (and by the server adapters if they build
hosts with parameters). End-to-end tests over the in-memory transport, both
modes: a message larger than `maxBufferSize` arrives; a peer that does not
declare support gets today's behavior; a ping between fragments; a fragment
stream over the cap is dropped with an error.
Tests: `crdt_lf_sync` VM + chrome, `crdt_socket_sync` VM + chrome, dart_frog,
serverpod.
Commit: `feat(sync): large messages in server-client and relay modes (#225)`.

**Step 5 — Phase A docs and comments pass.** Load `writing-dartdoc` and
`writing-comments`. Dartdoc of the new members; a short "Large messages"
paragraph in `docs/docs/connectors/sync/connection.mdx` (big messages pass,
the parameters, no wire details); the new optional fields in
`relay-protocol.mdx` (a relay that ignores them keeps working); CHANGELOG
bullets of
`crdt_lf_sync` (0.2.0) and `crdt_socket_sync` (0.11.0), `--`. Message code
table in the `crdt_lf_sync` `CLAUDE.md`.
Commit: `docs(sync): large messages (#225)`.

**Step 6 — Phase A gate.** Tests of `crdt_lf_sync`, `crdt_socket_sync` (+
`example/`, `client_example/`), dart_frog and serverpod (+ examples),
greyhound client and Dart servers, `crdt_lf_recipes`; coverage of
`crdt_lf_sync` (≥ 90) and `crdt_socket_sync` (≥ 85); `melos run format`,
`melos run analyze`, `add_license_check`, `recipes_check`. Fix what fails.
Commit (only if something changed): `fix(sync): phase A gate (#225)`.

**Step 7 — Phase A code review.** See "Code reviews". Level `high`, range =
phase A base..HEAD. Then a fix step (fresh agent), tests of step 6 again.
Commit: `fix(sync): phase A review (#225)`.

### Phase B — peer-to-peer core in `crdt_lf_sync`

Base commit of the phase: record it in the Log at the start of step 8.

**Step 8 — `CRDTSyncClient` and generic `CRDTReplica` (D14).** Add the
interface in `common/client/`, `CRDTSocketClient implements` it,
`CRDTReplica<C extends CRDTSyncClient>`. Fix every user in the repo: e.g.
`ConnectionChip` takes a `CRDTSocketClient`
(`crdt_lf_recipes/lib/offline_first_replica/note_page.dart:84`),
`SharedNote.replica` in the presence recipe, greyhound
(`client/lib/src/services/room/room_host.dart:105` reads only status
members), `crdt_socket_sync` examples. Grep `CRDTReplica` across `packages/`,
`apps/`, `docs/`.
Tests: `crdt_lf_sync` replica tests (new: inferred client type, an
interface-only client), plus every package that uses `CRDTReplica`.
Commit: `feat(crdt_lf_sync)!: CRDTSyncClient and generic CRDTReplica (#225)`.

**Step 9 — Signaling (D2, D3, R3, R8).** Signaling messages (codes `60–79`):
join (room, peer id, optional token, fragment support not needed), joined
(peers in the room), peer joined / left, signal (to / from, opaque payload),
error (room full, refused). `SignalingChannel` interface; a transport-free
client over a `TransportConnector` (reconnect with `ConnectionLifecycle` or
its own loop; re-join after reconnect); `SignalingHost` with
`acceptConnection`, rooms, `maxPeers` (8), `authorize`, presence, forwarding
of opaque payloads, ping. New libraries `signaling.dart`,
`signaling_server.dart`; module table; portability test.
Tests over the in-memory transport: join / leave / presence, room full,
refused by `authorize`, payload forwarded only to its target, host stop,
client reconnect re-joins.
Commit: `feat(crdt_lf_sync): transport-free signaling (#225)`.

**Step 10 — Peer link (one link, two peers).** Peer messages (codes
`40–59`, D5). A link over one `TransportConnection`: codec + fragments (phase
A, negotiated in `peerHello`), outbound queue, symmetric hello with a
`HandshakeGate` and timeout, protocol version check, capabilities checked
both ways (D6), same-`PeerId` refusal (D7), the `PeerAuthenticator`
extension point (R4: optional `peerHello` field, no-op default, a refusal
closes the link), `peerState` with snapshot only
when needed and `import(merge: true)` (D10), local changes out, remote
changes in (no forwarding, D4), ping with version vector and the anti-entropy
answer, pong, errors.
Tests: two documents on one in-memory connection: converge from empty, from
diverged histories, with a snapshot on one side, concurrent snapshots → a
`SyncFault`, incompatible capabilities → the reader gets `incompatibility`,
the other closes the link only, same `PeerId` refused, a test authenticator
that refuses closes the link, large state through fragments, a gap closed by
the ping.
Commit: `feat(crdt_lf_sync): symmetric peer link (#225)`.

**Step 11 — `TransportPeerClient` (N peers).** `PeerConnector` interface
(`dial(PeerId)` → `TransportConnection`, incoming links stream) and
`TransportPeerClient implements CRDTSyncClient`: joins the room through a
`SignalingChannel`, opens one link per present peer (lower `PeerId` dials,
D4), accepts incoming links, at most one link per peer, reconnect of the
dialed links (`ConnectionLifecycle` per link), status (D9), `peers` stream,
`faults`, `incompatibility`, no plugins (D11), `dispose` order. Library
`peer.dart`. An in-memory `PeerConnector` test helper (on top of
`in_memory_transport.dart`).
Tests: three to eight peers converge; a peer that leaves and comes back
catches up; a late joiner; edits made offline arrive on reconnect; a missing
link (partial mesh) closes by the ping; status stays `connected` alone; works
inside `CRDTReplica` with storage.
Commit: `feat(crdt_lf_sync): TransportPeerClient (#225)`.

**Step 12 — Phase B gate.** Coverage of `crdt_lf_sync` ≥ 90 (add the
missing scenarios, not duplicates); VM + chrome; tests of the packages that
use `crdt_lf_sync`; format; analyze.
Commit (only if something changed): `test(crdt_lf_sync): phase B gate (#225)`.

**Step 13 — Phase B code review.** Level `high`, range = phase B base..HEAD.
Fix step, tests of step 12 again.
Commit: `fix(crdt_lf_sync): phase B review (#225)`.

### Phase C — `crdt_webrtc_sync`

Base commit of the phase: record it in the Log at the start of step 14.

**Step 14 — Create the package.** Follow the `new-package` skill: folder
`packages/adapters/sync/webrtc`, pubspec (`crdt_lf_sync`,
`webrtc_interface`, `web_socket_channel`; dev: `dart_webrtc`, `test`,
`ws_lint`), melos, CI job (`min_coverage: 90`, chrome tests), codecov,
dependabot, the `[sync]` issue templates "Package" dropdown, root README,
local `CLAUDE.md`, SPDX headers. Port the spike test as the first chrome
integration test (`@TestOn('browser')`).
Checkpoint: ask the user to allow a **draft PR** `issues/225 → epic/sync` to
run the CI (R6). If the WebRTC test fails on CI for mDNS, pass the Chrome
flag that turns mDNS candidates off through `dart_test.yaml` (find the exact
flag name), only for tests.
Commit: `feat(crdt_webrtc_sync): package skeleton (#225)`.

**Step 15 — DataChannel connection and peer connector.** A
`TransportConnection` over an `RTCDataChannel` (binary messages, close and
error handling, backpressure thresholds D13). A `PeerConnector` over a
`SignalingChannel`: offer / answer / ICE as opaque signaling payloads, lower
`PeerId` offers, `createPeerConnection` injected, RTC configuration map with
the Google STUN default (D12), cleanup of the peer connection on close.
VM tests with fake `RTCPeerConnection` / `RTCDataChannel` (implementing
`webrtc_interface`) for the logic; chrome tests with `dart_webrtc` for the
real path (two peers, one page, in-memory signaling).
Commit: `feat(crdt_webrtc_sync): DataChannel transport and peer connector (#225)`.

**Step 16 — WebSocket signaling and the ready-made client.** The WebSocket
`TransportConnector` for signaling (R7); a `dart:io` signaling server library
around `SignalingHost` (own library, kept out of the portable ones);
`WebRtcPeerClient` (or a factory) that wires `TransportPeerClient` +
signaling URL + `createPeerConnection` with the defaults. Turnkey: the
client needs only the signaling URL, the document and `createPeerConnection`;
the server only a port (plus optional `authorize`, `maxPeers`). Everything
else has a default. VM tests for the
server; chrome end-to-end test: the server runs in the VM through
`spawnHybridUri`, two or three peers in the browser converge.
Commit: `feat(crdt_webrtc_sync): WebSocket signaling and WebRtcPeerClient (#225)`.

**Step 17 — Example and recipe (D19).** `example/`: signaling server
(`bin/`), pure-Dart web client on `dart_webrtc` (a shared text), README with
how to run (two tabs), a test (hybrid server + two clients). Recipe manifest
in `crdt_lf_recipes/recipes/` pointing at the example files and its test,
recipe page `docs/docs/recipes/<id>.mdx` + `docs/sidebars.ts`.
`melos run recipes_check`.
Commit: `feat(crdt_webrtc_sync): example and recipe (#225)`.

**Step 18 — Phase C gate and code review.** Coverage ≥ 90 (VM), chrome
tests, format, analyze, `add_license_check`. Then review, level `medium`,
range = phase C base..HEAD. Fix step, gate again.
Commits: `test(crdt_webrtc_sync): phase C gate (#225)` (if needed),
`fix(crdt_webrtc_sync): phase C review (#225)`.

### Phase D — docs, Greyhound check, final gate

**Step 19 — Docs and comments pass (phases B and C).** Load
`writing-dartdoc` and `writing-comments` first. Dartdoc of every new public
member (compact for the `crdt_lf_sync` adapter-author API); inline comments
only where needed. Docs pages of D20 (except what step 5 did), following
"Principles": setup and use cases, no protocol details. CHANGELOGs (one bullet per feature, `--`, issue link): the
breaking D14 bullet in `crdt_lf_sync` and `crdt_socket_sync`, `crdt_webrtc_sync`
0.1.0 "Initial release". The D15 rule in the READMEs and `CLAUDE.md` files.
`melos run docs_bs` and `docs_build` (no broken link), `skills_check`,
`recipes_check`.
Commit: `docs: peer-to-peer sync (#225)`.

**Step 20 — Greyhound feasibility check (read-only).** Do not change
`apps/greyhound_markdown`. Check against its code and write the result in the
Log, one line per criterion, with the file and line that prove it:
1. its `CRDTReplica` can take the peer client instead of the relay client
   with no change to the libraries;
2. it can run on Flutter web with `flutter_webrtc`'s `createPeerConnection`
   (versions resolve with the app's constraints: `dart pub` dry check in a
   scratch copy, not in the app);
3. the signaling messages are plain JSON, defined in one place of
   `crdt_lf_sync`, so a Cloudflare Worker could mirror them the way
   `server/src/protocol.ts` mirrors the relay protocol (the follow-up writes
   the contract page when it builds the Worker);
4. its persistence stays as it is.
List what is missing (R5: cursors). If a criterion fails, stop and report.
Commit: `docs: issue 225 Greyhound feasibility check`.

**Step 21 — Final quality gate.** Root `CLAUDE.md` "Quality gate": tests of
every touched package and of the packages that use them (VM + chrome / flutter
test), examples, greyhound client and Dart servers, recipes; coverage
(`crdt_lf_sync` ≥ 90, `crdt_socket_sync` ≥ 85, `crdt_webrtc_sync` ≥ 90,
adapters as in `main.yaml`); `melos run format` (list changed files), `melos
run analyze`; `add_license_check`, `recipes_check`, `skills_check`. Report the
output as it is.
Commit (only if something changed): `chore: issue 225 quality gate`.

**Step 22 — Final code review.** Level `medium`, range = `epic/sync..HEAD`,
focus: consistency between code, dartdoc, docs pages and CHANGELOGs; public
API names across the three packages; leftovers. Fix step; re-run the parts of
the gate the fixes touch.
Commit: `fix: issue 225 final review`.

**Step 23 — Wrap up.** Delete this file (`git rm PLAN_225.md`), write the PR
description (summary, breaking change, follow-ups D22) in the final message
for the user. Do not push.
Commit: `chore: remove the issue 225 plan`.

## Code reviews

Where, and why there:

| After | Level | Why here |
| --- | --- | --- |
| Step 6 (phase A) | high | Requested by the user. It changes the wire and the send path of **every** mode; old peers must keep working. Reviewing it alone keeps the P2P diff out of the way. |
| Step 12 (phase B) | high | The riskiest code: a new protocol, concurrency (hello race, two dials, reconnect), convergence, and a breaking API. Everything in phase C builds on it. |
| Step 18 (phase C) | medium | Platform code: resource leaks (peer connections, channels, subscriptions), backpressure, close paths. Smaller logic. |
| Step 21 (final) | medium | Cross-cutting: docs vs code, names, CHANGELOGs, leftovers. |

How: the orchestrator records the base commit of each phase in the Log. A
fresh agent runs the `code-review` skill at the level above on the phase
range (`<base>..HEAD`). If the skill does not take a commit range, the agent
reviews `git diff <base>..HEAD` itself with the same focus. The orchestrator
reads the findings. Then a second fresh agent fixes the confirmed ones, with
a test for each bug. Findings that are judged wrong are written in the Log
with the reason. No `max` / `ultra` level unless the user asks.

## Checkpoints with the user

- Step 14: draft PR for the CI (R6).
- Any finding that changes a decision of this file: stop and ask.
- End: the PR is opened by the user.

## Log

| Date | Step | Result | Open points |
| --- | --- | --- | --- |
| 2026-12-07 | 1 | `git mv packages/core/crdt_socket_sync packages/adapters/sync/socket` (ignored files moved too). Updated: package `pubspec.yaml` (`repository:`, `ws_lint` path one level deeper) and `example/` / `client_example/` pubspecs (`_internal` paths); `main.yaml` (filter + `working_directory`), `codecov.yml`, `dependabot.yml` (entries moved into the `adapters/sync` block), `.vscode/launch.json`, root `README.md` (link + tree), greyhound `README.md`, `protocol.ts` header (now points at the real files in `crdt_lf_sync`, the old `packages/crdt_socket_sync/...` lines were stale since the 153 split), 5 docs pages, the 3 package READMEs, `tree/main` links in the CHANGELOG (tag links keep the old path), `scripts/flutter_example_bs.dart`. Gitignored, in place: root `CLAUDE.md` (bullet moved to adapters), `.claude/skills/fix-issue/SKILL.md`. `melos bootstrap` failed once (pub get of the package also resolves `example/`, whose overrides were stale): fixed the example overrides by hand, re-run → `31 packages bootstrapped`; lockfile/overrides diffs are path-only. `git grep "core/crdt_socket_sync"` → only tag links in the CHANGELOG + this plan. `melos list` shows `crdt_socket_sync 0.10.3 packages/adapters/sync/socket`. Tests (`fvm dart test` unless said): socket +22, socket chrome +5, socket/example +8, socket/client_example `flutter test` +1, dart_frog +8, chrome +1, dart_frog/example +6, dart_frog/relay_example +2, serverpod +9, chrome +1, serverpod/example +6, serverpod/relay_example +2, crdt_lf_recipes `flutter test` +41, greyhound client `flutter test` +114 ~1 (skipped e2e), greyhound server_dart_frog +1, server_serverpod +1: all passed. `melos run format` exit 0, 0 files changed; `melos run analyze` exit 0 (31 SUCCESS); `recipes_check` exit 0. | Package `CLAUDE.md` files of socket, `crdt_lf_sync`, dart_frog, serverpod, greyhound name no path: unchanged. The root `CLAUDE.md` and the socket `CLAUDE.md` still name `factory_example`, the folder is `shared_examples_infrastructure` (pre-existing, not touched). |
| 2026-12-07 | 2 | Spike in `/tmp/issue225_webrtc_spike` (not in the repo): `webrtc_interface` 1.6.0, `dart_webrtc` 1.9.0 (`web` 1.1.2, `test` 1.33.0), Dart 3.13.4, Chrome 158 headless. 21 tests, run as `caffeinate -d -i <sdk>/bin/dart test -p chrome` (dart2js, +21 passed) and `-c dart2wasm` (+20 passed, before the zone test was added). D1 and D13 hold. **Size:** 16 KiB, 64 KiB, 256 KiB arrive intact both ways (0–15 ms); 256 KiB + 1, 1 MiB and 4 MiB throw synchronously in `send` ("larger than max-message-size"; SDP `a=max-message-size:262144`), the channel stays open. **10 MiB loop, no backpressure:** `send` accepts all of it (`bufferedAmount` up to 10 MiB, grows synchronously by the message size); the hard cap is 16 MiB: at `bufferedAmount` 16 777 216 `send` throws `OperationError` "send queue is full", channel stays open. **With backpressure** (wait on `onBufferedAmountLow` when `bufferedAmount + frame > high`): high/low 256K/64K, 1M/256K, 4M/1M, 8M/2M with 16–256 KiB frames all give ~31–36 MiB/s on loopback, in order; 1M/256K = 12 waits per 10 MiB; `onBufferedAmountLow` fires once per crossing. Random ~2 s stalls in about 1 of 10 transfers, with any setting (loopback noise). **mDNS:** with no ICE servers (host `.local` candidates only) the link never opens on this Mac (ICE stays `new`, 15 s timeout, 3 runs); with the D12 Google STUN default it opens in 13–90 ms (needs internet); with Chrome flag `--disable-features=WebRtcHideLocalIpsWithMdns` (in `dart_test.yaml` → `override_platforms: chrome: settings: arguments:`) it opens offline in 3–6 ms. **Close:** `channel.close()` → both sides get `Closed` in ~6 ms, 1 MiB still buffered is delivered before the remote close; `pc.close()` alone → local and remote channels `Closed` in ~6 ms, the remote pc stays `connected` (no event in 200 ms). Clean order: close the channel, wait for `Closed`, then `close()` both pcs. **Recommended defaults:** `maxFrameSize` 64 KiB (R1; whole frame must stay ≤ 256 KiB on WebRTC, so fragments are mandatory there); backpressure high 1 MiB, `bufferedAmountLowThreshold` 256 KiB. | Gotchas for steps 14–15: callbacks (`onMessage`, `onDataChannel`, `onBufferedAmountLow`, …) run in the root zone, so errors escape the caller's zone; `send` throws synchronously (dart2js `UnknownJsTypeError` / `JSObject`, wasm `JSValue`): catch `Object`; `messageStream` / `stateChangeStream` are sync broadcast and never close: listen in `onDataChannel` at once, use the `Closed` state as the end; the remote channel is `Connecting` inside `onDataChannel`, wait for `Open`; `state` stays `Open` right after `close()` (no `closing`); the cached `connectionState` getter stays `connected` after `pc.close()`; `addCandidate` needs the remote description first (queue) and bangs `sdpMid!`; `RTCDataChannelInit.binaryType` defaults to `'text'` (Chrome's real default is `arraybuffer`, checked). Not checked: Firefox/Safari limits, the cause of the mDNS failure (guess: macOS Local Network permission for the test Chrome), how long the remote pc takes to leave `connected`. |
| 2026-12-07 | 3 (start) | Phase A base commit: `1c17f27230030e32dea3483fe5efae8dc1e08358`. | |
| 2026-12-07 | 3 | `crdt_lf_sync/lib/src/common/common/`: `MessageType.fragment(9)` + `FragmentMessage` (`messageId`, `index`, `count`, `data` base64, `documentId` always `''`) in `message.dart`, decoded by `Message.fromJson` (so every mode's decoder reads it); new `fragment.dart` (not exported by `common.dart`: internal for step 4): `Fragmenter({maxFrameSize = Protocol.maxFrameSize})` (`fits(frame)`, lazy `split(frame)` with a per-instance message id counter; chunk = `((maxFrameSize - 256) ~/ 4) * 3` so each JSON-encoded fragment ≤ `maxFrameSize` before compression; `minFrameSize` 1024, below → `ArgumentError` `[Fragmenter]`), `FragmentReassembler({maxMessageSize = Protocol.maxMessageSize})` (`add(fragment)` → whole frame on the last fragment, else `null`; throws `FragmentReassemblyException` `[FragmentReassembler] …` and drops the message on malformed / out-of-order / restarted id / cap / too many pending), `Protocol.maxFrameSize` 64 KiB, `Protocol.maxMessageSize` 64 MiB. Tests: new `test/src/common/fragment_test.dart`, `message_test.dart` (10 types, fragment round trip). In `packages/core/crdt_lf_sync`: `fvm dart test` +450 all passed; `caffeinate -d -i fvm dart test -p chrome` +424 all passed; `fvm dart analyze --fatal-infos --fatal-warnings lib test` no issues; `fvm dart format --line-length 80 --set-exit-if-changed lib test` 0 changed. | `maxMessageSize` caps the bytes of **all** unfinished messages together (one rule that also bounds a single message), plus a fixed `FragmentReassembler.maxPendingMessages` = 32: without it a peer could open many ids with tiny fragments. Step 4: one reassembler + fragmenter per connection; send large messages one at a time per connection (only small ones between fragments, R2), so a well-behaved peer has ≤ 1 pending; a whole frame that decodes to a `FragmentMessage` again must be refused (no nesting); the fragment frame goes through the compressor again (it must: the receiver always decompresses); the 256-byte header reserve assumes the default JSON codec (a custom `messageCodec` must encode `FragmentMessage` too); validate `maxFrameSize ≥ Fragmenter.minFrameSize` in the client/host constructors, since a `Fragmenter` built inside `connect` would throw where the error is swallowed. |
| 2026-12-07 | 4 | Wire field `acceptsFragments: true` (written only when true; absent = `false`) in `handshakeRequest`, `handshakeResponse`, `relayHello`, `welcome`. Clients always declare it; sessions always declare it in the response / welcome and set `peerAcceptsFragments` from the request / hello (after the protocol version check); a side fragments only toward a peer that declared it, else the frame goes whole as today (overflow included). `ConnectionLifecycle`: one `Fragmenter` per client (built in the constructor, so `maxFrameSize < 1024` throws `ArgumentError` `[Fragmenter]` from the client constructor), one `FragmentReassembler` + `peerAcceptsFragments` per connect; an incoming fragment calls `recordPong()` (R2); a `FragmentReassemblyException` becomes a `SyncFault` ("join a fragmented message"), the connection stays up. `ClientSession`: `Fragmenter` + `FragmentReassembler` per session; a `FragmentReassemblyException` emits a session error event and answers `INVALID_MESSAGE` (documentId `''`), connection stays up; fragments already counted as activity. `SessionHostServer` validates `maxFrameSize` with `Fragmenter.checkMaxFrameSize`. `fragment.dart`: `Fragmenter.enqueue` (routing), `FragmentReassembler.join` (decodes the whole frame, refuses one that is a `FragmentMessage` again), later fragments of a dropped message are skipped silently (one error per message; set bounded by `maxPendingMessages`). `OutboundQueue` (public, additive): rewritten as an explicit queue + pump; `addAll(frames)` takes and counts one frame at a time (D17), `add(data, urgent: true)` goes right after the frame in flight. New parameters `maxFrameSize` / `maxMessageSize` (nullable, default `Protocol.*`) on `TransportClient`, `TransportRelayClient` (+ `.test`), `SessionHostServer`, `DocumentSessionHost`, `RelaySessionHost`, `DocumentClientSession`, `RelayClientSession`, `ClientSession.base`, forwarded by `WebSocketClient`, `WebSocketRelayClient`, `WebSocketServer`, `WebSocketRelayServer` (+ `.test`). dart_frog / serverpod take a host built by the user: untouched. Tests: `outbound_queue_test` (+4), `fragment_test` (+4, cap test extended), message tests (+2, old-build tests assert `false`), clients + host constructor checks (+3), `transport_client_timers_test` fragment liveness (+1), e2e in `sync_test` "Large messages" and `relay_test` "large messages" (4 each: larger than `maxBufferSize` both ways + late joiner, peer without the field gets whole frames, ping/pong between fragments with a slow in-memory link (`sendDelay` added to `in_memory_transport.dart`), over `maxMessageSize` dropped with an error); socket real-loopback tests now send a change larger than `maxBufferSize` with the limits passed to the WebSocket classes. Mutation checks: without `recordPong()` on fragments, without urgent ping/pong, the new tests fail. Commands: `crdt_lf_sync` `fvm dart test` +472 all passed; `caffeinate -d -i fvm dart test -p chrome` +445 all passed; socket `fvm dart test` +22, chrome +5, all passed; dart_frog `fvm dart test` +8; serverpod `fvm dart test` +9; analyze `--fatal-infos --fatal-warnings lib test` no issues and format `--line-length 80 --set-exit-if-changed lib test` 0 changed in `crdt_lf_sync` and socket. | Deviations: only **ping and pong** go between fragments; every other message keeps FIFO order behind a large one (the handshake response / welcome before broadcasts, pushes in causal order). R2 says "a ping or a small message can": this is the narrower reading, chosen to keep the protocols' ordering. Fixed a pre-existing race in `relay_test` "awareness flows through the relay" (it waited on the join state, not on the cursor it asserts; the queue timing made it lose): it now waits for `cursor == 3`. Open: a large message that **waits** behind another is not counted in `maxBufferSize` (only the fragment in flight is, D17 literal), so a stuck consumer fed only large messages grows memory; `SyncFault.error` / the session event carry `FragmentReassemblyException`, which is not exported; fragments go through the session codec, so a custom `messageCodec` must encode `FragmentMessage` (else the send fails with `StateError` `[Fragmenter]`); `peerAcceptsFragments` on `ClientSession` is a `@protected` field (existing pattern there); docs pass (step 5): `relay-protocol.mdx` field, `connection.mdx` paragraph, CHANGELOGs, `protocol.ts` mirror stays as is (D17). |
| 2026-12-07 | 5 | Skills `writing-dartdoc` / `writing-comments` loaded first. Dartdoc: `Protocol.maxFrameSize` / `maxMessageSize` (default, what happens past it), `MessageType.fragment` + `FragmentMessage` (real constructor doc), `acceptsFragments` fields link `[FragmentMessage]`, `OutboundQueue` template (urgent goes ahead) + `addAll`, `ClientSession` class bullet + `peerAcceptsFragments`, `SessionHostServer.maxFrameSize` / `maxMessageSize` (`null` = `Protocol.*`), new template `sync_limits` (`null` limits take the defaults; `ArgumentError` below 1024) on `ClientSession.base`, macro on `SessionHostServer`, `TransportClient`, `TransportRelayClient`; both client class docs link the new docs section; public docs no longer link the unexported `Fragmenter`. One comment in `Fragmenter.enqueue` (why only ping/pong are urgent). Docs: `connection.mdx` "Large messages" (both modes, a `WebSocketClient` example with both limits, `null` = `Protocol.*`, faults, old peers get whole frames; frontmatter), `relay-protocol.mdx` (optional `acceptsFragments` on hello/welcome, row 9 fragment, section "Large messages (optional)": a relay that skips it keeps working; fragment fields; join / activity / bound + `INVALID_MESSAGE`), `compatibility.mdx` (fragment among the shared frames), `both-modes.mdx` table row. CHANGELOG: `crdt_lf_sync` 0.2.0 (2 bullets), `crdt_socket_sync` 0.11.0 (1 bullet), `--`. Versions: repo convention bumps `version:` with the new entry (d858199f did 0.10.3 + 0.1.0 that way), so `crdt_lf_sync` 0.2.0, `crdt_socket_sync` 0.11.0 with `crdt_lf_sync: ^0.2.0`; `melos bootstrap` → 13 lockfiles (version lines only) + socket `client_example/lib/generated.dart` (version string). `crdt_lf_sync` `CLAUDE.md` (gitignored, in place): code table with `9` fragment, a large-messages gotcha, `protocol.ts` exception. Commands: in `crdt_lf_sync` and socket, analyze `--fatal-infos --fatal-warnings lib test` no issues, format `--line-length 80 --set-exit-if-changed lib test` 0 changed, `fvm dart test` +472 / +22 all passed; `melos run docs_bs` SUCCESS, `melos run docs_build` SUCCESS (`onBrokenLinks` / `onBrokenAnchors: throw`; anchors `large-messages`, `large-messages-optional` present). No untracked files. | Constraints left out of range on purpose (D18: patch of a dependent only if touched): `crdt_socket_sync_dart_frog` `crdt_socket_sync: ^0.10.3`, `crdt_lf_recipes` `^0.10.2`, greyhound client `^0.10.0`, `crdt_socket_sync_serverpod` `crdt_lf_sync: ^0.1.0`; melos path overrides resolve them, pub would not: fix at release (final step). `crdt_lf_sync` 0.1.0 is still unreleased (`--`) under 0.2.0. Chrome tests not re-run (docs-only change in lib). |
| 2026-12-07 | 6 | Phase A gate, all green, no code change. VM (`fvm dart test`): `crdt_lf_sync` +472, socket +22, socket/example +8, dart_frog +8, dart_frog/example +6, dart_frog/relay_example +2, serverpod +9, serverpod/example +6, serverpod/relay_example +2, greyhound server_dart_frog +1, server_serverpod +1. Chrome (`caffeinate -d -i fvm dart test -p chrome`, all four run it in CI via `dart_package.yaml`): `crdt_lf_sync` +445, socket +5, dart_frog +1, serverpod +1. `fvm flutter test`: socket/client_example +1, `crdt_lf_recipes` +41, greyhound client +114 ~1 (skipped e2e). All passed. Coverage (VM, root `CLAUDE.md` commands, old `coverage/` removed first): `crdt_lf_sync` 91.9% (2430/2644, min 90), `crdt_socket_sync` 92.5% (74/80, min 85); phase A files: `fragment.dart` 78/79, `outbound_queue.dart` 83/83, `connection_lifecycle.dart` 132/140, `client_session.dart` 128/153. `melos run format` exit 0 (31 packages, 0 changed); `melos run analyze` exit 0 (31 "No issues found"); `add_license_check` exit 0; `recipes_check` exit 0. `git status` clean before this row (`coverage/` ignored). | None new. Step 5 open points still stand (dependent constraints at release, waiting large messages outside `maxBufferSize`). |
| 2026-12-07 | 7 (fix) | Phase A review fixes, all in `crdt_lf_sync` (no socket / adapter code change). **1** New `Protocol.errorMessageTooLarge` (`MESSAGE_TOO_LARGE`): `ClientSession` answers it when the reassembler drops a message for the byte cap (`FragmentReassemblyException.tooLarge`; other join failures stay `INVALID_MESSAGE`); `CRDTSocketClient.handleErrorMessage` turns it into a `SyncFault` (`error` = the `ErrorMessage`), status unchanged, in both modes. `RelaySyncManager(maxMessageSize:)` (passed by `TransportRelayClient`) pushes the oldest pending changes in batches whose base64 stays under its own `maxMessageSize` − 1 KiB (one change at least), `RelayPendingQueue.takeInFlight([count])`. A refused push stays unacknowledged: parked until the next welcome (see open points). **2** `ConnectionLifecycle`: a frame larger than `maxFrameSize` delays the pong timeout by its size at 64 KiB/s (a pipe model, cumulative), at most 9 more `pingTimeout`s (10 in all). **3** `OutboundQueue.addAll(frames, size:)`: the first two unfinished multi-frame messages (sent / next) count nothing, the others count `size` while they wait, so a stuck consumer overflows; small messages still queue behind a large one. **4** `Fragmenter` probes once whether the codec encodes a `FragmentMessage`; if not, frames go whole (today's behavior). **5** `ConnectionLifecycle` closes the old queue on a transport error and before a new connect, binds `onSend` to its own transport, and ignores send errors of a replaced queue. **6** `common.dart` exports `fragment.dart show FragmentReassemblyException`. **7/8** `relay-protocol.mdx` "Large messages (optional)": ids per direction and connection, sender-chosen piece size, interleaving accepted, every receiver error (malformed, out of order, restarted id, > 32 in progress, byte cap → `MESSAGE_TOO_LARGE`, nested), one error per message, what the client does; `connection.mdx`: same `maxMessageSize` on both sides, "A long upload", "A message the other side refused" (both directions, later edits depend on it), faults section link. **9** `ClientSession.peerAcceptsFragments` removed: the four opening messages implement `OpeningMessage` (unexported, `fragment.dart`); `ClientSession` and `ConnectionLifecycle` read the flag off it (client setters removed too). Dartdoc: `SyncFault` / `faults` cover a dropped client message, `OutboundQueue` template + `pendingBytes`, `FragmentMessage` (no "only ping/pong" claim). Tests (each fails on its fix reverted, checked by mutation): `relay_test` "a message over the relay maxMessageSize is refused with a fault" (replaces the `INVALID_MESSAGE` one), "pending changes larger than maxMessageSize go in several pushes"; `sync_test` "a message over the server maxMessageSize is refused with a fault", "a long upload on a buffering transport keeps the connection" (`InMemoryConnector.uploadBandwidth`: send completes at once, delivery at a byte rate); `transport_client_timers_test` "a large upload delays the pong timeout, up to ten timeouts", "messages queued on a broken transport never reach the next one"; `outbound_queue_test` "waiting multi-frame messages count, so a stuck consumer overflows", "a small message queues behind a large one that waits", "a waiting multi-frame message stops counting once it is next"; `fragment_test` "a codec that cannot encode a fragment gets the frame whole" (replaces the `StateError` one); `protocol_test` new code in the recoverable list. Commands: `crdt_lf_sync` `fvm dart test` +480, `caffeinate -d -i fvm dart test -p chrome` +453, coverage 91.9% (2478/2697); socket `fvm dart test` +22 (coverage 92.5%, 74/80), chrome +5, `example/` +8; dart_frog +8; serverpod +9; `crdt_lf_recipes` `fvm flutter test` +41; greyhound client +114 ~1; all passed. `melos run format` exit 0 (0 changed), `analyze` exit 0 (31 no issues), `add_license_check` exit 0, `docs_bs` + `docs_build` SUCCESS. CHANGELOGs unchanged (bullets still true). `crdt_lf_sync` `CLAUDE.md` gotcha updated. | Finding 1 deviation: "later edits keep syncing" holds for batches, not for one change over the receiver's cap: every later change depends on it (`deps: _log.frontiers`, `crdt_lf` `document.dart:953`), peers skip it (`importChanges`), and pushing past it would leave a hole the welcome reconciliation cannot see (per-peer max only), so the refused push stays parked and faults again after each welcome. Server–client mode: no batching of the post-handshake `changes` message (refused batch + later dependent batches → one `OUT_OF_SYNC` per change → one resync each → storm); only the fault. Not done, not checked by a run (from reading the code): a welcome / handshake response over the client's cap likely fails the join (fault + handshake timeout + reconnect loop). The 64 KiB/s floor and the 10× bound are private constants. `OpeningMessage` is unexported but appears as an implemented type of four public messages. |
| 2026-12-07 | 7 (review) | Phase A review (high, `1c17f272..HEAD`): 9 findings, all confirmed and fixed (see the step 7 fix row). Rejected: none. Accepted deviations: a single change over the receiver cap stays parked (later changes depend on it); server-client mode faults without batching (batching would multiply `OUT_OF_SYNC` resyncs). | Unverified: a welcome / handshake response larger than the client `maxMessageSize` may fail the join each time. |
| 2026-12-07 | 8 (start) | Phase B base commit: `58cec1473c4c78b269538b28371765b062feef3f`. | |
| 2026-12-07 | 8 | New `crdt_lf_sync/lib/src/common/client/sync_client.dart`: `abstract interface class CRDTSyncClient` (`CRDTDocument get document`, `ConnectionStatus get connectionStatusValue`, `Stream<ConnectionStatus> get connectionStatus`, `Stream<SyncFault> get faults`, `SyncFault? get lastFault`, `SyncIncompatibility? get incompatibility`, `Future<bool> connect()`, `Future<void> disconnect()`, `void dispose()`), one-line dartdoc each. `CRDTSocketClient implements CRDTSyncClient` (`@override` on the 9 members, no other change). `CRDTReplica<C extends CRDTSyncClient>`, `static Future<CRDTReplica<C>> open<C extends CRDTSyncClient>({… C Function(CRDTDocument document)? sync …})`, `final C? client`; `_release` takes a `CRDTSyncClient?`. Exports: `replica.dart` adds `sync_client.dart` + the types of its members (`status.dart`, `sync_fault.dart`, `incompatibility.dart`), so socket users get them through the re-exported replica library (D15); `client.dart` and `relay_client.dart` also export `sync_client.dart`. Module table / portability test unchanged (same module, same barrels). Users: widened to `CRDTSyncClient` (read only interface members): `ConnectionChip` (`crdt_lf_recipes/lib/offline_first_replica/note_page.dart`, its `crdt_socket_sync/client.dart` import became unnecessary and was removed), `ConnectionIndicator` (`socket/client_example/lib/connection_indicator.dart`). Concrete: `SharedNote.replica` → `CRDTReplica<WebSocketRelayClient>` (`presence_cursors/presence.dart`; its test reads `client!.sessionId`). Unchanged and compiling: greyhound `room_host.dart` (raw `CRDTReplica` = `CRDTReplica<CRDTSyncClient>`, reads only status members), `open_note.dart`, `open_outline.dart`, recipe tests, docs pages (hand-written blocks read only `document` / `close`). Tests (`replica_test.dart`): "infers the client type from sync" (`isA<CRDTReplica<TransportClient>>()` + reads `client!.author`, which compiles only with the concrete type), "syncs through a client that implements only the interface" (connect on open; dispose before the write and the storage close). Commands: `crdt_lf_sync` `fvm dart test` +482, `caffeinate -d -i fvm dart test -p chrome` +455; socket `fvm dart test` +22, chrome +5, `example/` +8, `client_example/` `fvm flutter test` +1; `crdt_lf_recipes` `fvm flutter test` +41; greyhound client `fvm flutter test` +114 ~1; dart_frog +8; serverpod +9: all passed. `melos run format` exit 0 (0 changed), `melos run analyze` exit 0 (31 "No issues found"), `recipes_check` exit 0, `add_license_check` exit 0. | Breaking (for step 19 migration pages): a raw `CRDTReplica` annotation (e.g. `Future<CRDTReplica>`) now types `client` as `CRDTSyncClient?`: reading a socket-only member (`sessionId`, `author`, `messages`, `sendMessage`, `plugins`, `pendingChangesCount`, …) or passing it where a `CRDTSocketClient` is expected no longer compiles; fix with `CRDTReplica<WebSocketClient>` (or the relay client) or widen the parameter. Side effect of the new `replica.dart` exports: a file that imports `client.dart` / `relay_client.dart` next to `replica.dart` only for `ConnectionStatus` / `SyncFault` / `SyncIncompatibility` / `CRDTSyncClient` now gets an `unnecessary_import` info. No test file for `sync_client.dart` (an interface with no body; covered by the replica tests). Docs (`replica.mdx`, CHANGELOGs, migrations) left to step 19. |
| 2026-12-07 | 9 | New module `crdt_lf_sync/lib/src/signaling/` (imports only `common`; row `'signaling': {'common'}` in `module_boundaries_test.dart`), libraries `lib/signaling.dart` (`SignalingChannel`, `TransportSignalingClient`, messages, `ConnectionStatus`, `common`) and `lib/signaling_server.dart` (`SignalingHost`, `SignalingSession`, session-host types), both in `barrel_portability_test.dart`. **Wire** (plain JSON, all in `signaling/common/message.dart`, `documentId` = room): `60` join `{peerId, token?, protocolVersion}`, `61` joined `{peers: [..], protocolVersion}` (others only), `62` peerJoined `{peerId}`, `63` peerLeft `{peerId}`, `64` signal `{to, from?, payload: String}` (client omits `from`, host sets it). Errors, ping, pong are the shared `7`/`5`/`6`; codes in `SignalingProtocol`: `ROOM_FULL`, `JOIN_REFUSED`, `PEER_REPLACED`, `PEER_NOT_FOUND` (+ `UNSUPPORTED_PROTOCOL_VERSION`, `INVALID_MESSAGE`). No `acceptsFragments`: frames go whole. **Host** `SignalingHost({int maxPeers = 8, SignalingAuthorize? authorize, Compressor? compressor, int? maxBufferSize})` extends `SessionHostServer<SignalingSession>` (`acceptConnection`, start/stop/dispose, events); `typedef SignalingAuthorize = FutureOr<bool> Function(String room, PeerId peerId, String? token)` (a throw = refused + error event); `rooms`, `peersIn(room)`; `SignalingSession` (`room`, `peerId`) reuses `ClientSession` (codec, outbound queue, heartbeat, `refuse`, `refuseProtocolMismatch`). Join order: version, one join per connection, authorize, capacity (a replaced id does not count), then joined to the joiner queued before peerJoined to the others. Refusals answer the error and close the connection. Signal: forwarded only to `to` in the sender's room; absent → `PEER_NOT_FOUND`, before join / other room → `INVALID_MESSAGE`, connection stays up. Stop clears the rooms with no leave messages. **Same peer id twice**: the newer join wins; the older session gets `PEER_REPLACED` and is closed; others see `left` then `joined`; the older client stops (no reconnect fight between two tabs; a half-open old connection is replaced at once). **Client** `TransportSignalingClient({required TransportConnector connector, String? token, Compressor? compressor, Duration? pingInterval, pingTimeout, handshakeTimeout, int? maxBufferSize, int? maxReconnectAttempts, Duration? reconnectBaseDelay, reconnectMaxDelay, reconnectJitter})` on `ConnectionLifecycle` (reconnect forever with backoff, ping, rejoin on reconnect). `SignalingChannel`: `room`, `peerId`, `connectionStatusValue` / `connectionStatus` (`connected` = joined, also alone, D9), `peers`, `peerEvents` (`SignalingPeerEvent.joined/left`), `payloads` (`SignalingPayload{from, payload}`), `errors` (`ErrorMessage`), `refusal`, `join({room, peerId})`, `send(to, payload)`, `leave()`, `close()`. Peers are kept while reconnecting; the rejoin's `joined` is diffed (events only for changes). `ROOM_FULL` retries with the backoff; `JOIN_REFUSED` / `PEER_REPLACED` → status `error`, `UNSUPPORTED_PROTOCOL_VERSION` (from the host or a `joined` of another version) → `unsupported`; these stop until the next `join`. `RelayProtocol.reconnectDelay` now delegates to `backoffDelay` in `common/common/utils.dart` (same behavior, shared). Tests: `test/src/signaling/common/message_test.dart` (5), `client/transport_signaling_client_test.dart` (5), `server/signaling_host_test.dart` (8, raw frames), `signaling_test.dart` (14, e2e in memory: presence, room full then join, authorize refusal + throw, payload only to target + `PEER_NOT_FOUND`, host stop/restart, reconnect re-join with B seeing joined/left/joined, a peer gone during the outage, same peer id, ping, offline start, misuse). Mutation: the authorize-race guard and the join-timeout reset are each caught. Commands in `packages/core/crdt_lf_sync`: `fvm dart test` +516 all passed; `caffeinate -d -i fvm dart test -p chrome` +487 all passed; `fvm dart analyze --fatal-infos --fatal-warnings lib test` no issues; `fvm dart format --line-length 80 --set-exit-if-changed lib test` 0 changed; coverage total 92.6% (2879/3108), signaling: `message.dart` 99/99, `transport_signaling_client.dart` 157/158, `signaling_host.dart` 131/134, `signaling_channel.dart` 7/13 (toString/hashCode). | Deviation: the error frame is the shared `ErrorMessage` (7) with signaling codes, not a new code in 60–79 (like D5 for the peer protocol; reuses `ClientSession.refuse`). **Pre-existing bug (not fixed, outside step 9):** `HandshakeGate.perform` leaves the completer pending on timeout, so the next `connect()` returns the stale `pending` future and the reconnect loop hangs: a temporary probe showed `TransportRelayClient` with a 100 ms handshake timeout opens 1 connection in 500 ms (probe deleted). `TransportSignalingClient` resets the gate after a failed join; a shared fix in `HandshakeGate` would fix every client. Open: `token` is fixed per client (no refresh for expiring tokens); no payload size cap on the host beyond `maxBufferSize`; a peer that left and came back during our outage is not reported (the diff sees it present); `crdt_lf_sync` `CLAUDE.md` code table (`60-79` signaling) and the `MessageTypeValue` range list left to step 19. |
| 2026-12-07 | 9 (fix) | `HandshakeGate.perform` (`crdt_lf_sync/lib/src/common/client/handshake_gate.dart`) left its completer pending on timeout, so `inProgress` stayed `true` and the next `ConnectionLifecycle.connect()` returned the stale `pending` future forever (the reconnect loop hung; a late reply could also turn a failed attempt into `completed == true`). Fix: the timeout is a `Timer` that completes the attempt's own completer with `false` (cancelled when the reply wins); `reset` and the send-failure path share `_fail`. Every client is fixed; the `reset()` workaround in `TransportSignalingClient._performJoin` is removed. Tests (each fails with the old gate, checked by restoring `HEAD`'s file: 4 failures, incl. the existing signaling test "a join the host never answers retries on a new connection"): `handshake_gate_test` "a timed out perform does not block the next one", `transport_client_test` "a handshake that times out is tried again" (`fake_async`, fixed 5 s `Protocol.handshakeTimeout`: 3 attempts in 13 s), `transport_relay_client_test` "a hello that times out is tried again" (50 ms timeout, waits for the 2nd transport). Released: the same code is in every `crdt_socket_sync` tag with the gate (`v0.6.0`..`v0.10.2+1`, read at the tags, not run), so one "Fixed" bullet in `crdt_lf_sync` 0.2.0 and `crdt_socket_sync` 0.11.0. Commands: `crdt_lf_sync` `fvm dart test` +519, `caffeinate -d -i fvm dart test -p chrome` +490, analyze `--fatal-infos --fatal-warnings lib test` no issues, format `--line-length 80 --set-exit-if-changed lib test` 0 changed (exit 0); socket `fvm dart test` +22; dart_frog +8; serverpod +9; all passed. | `test/src/common/handshake_gate_test.dart` does not mirror `lib/src/common/client/` (pre-existing; test added there, file not moved). |
| 2026-12-07 | 10 | New module `crdt_lf_sync/lib/src/peer/` (imports only `common` today; row `'peer': {'common', 'signaling'}` in `module_boundaries_test.dart` per R8). No library yet: `lib/peer.dart`, its barrel-portability row and the `crdt_lf_sync` `CLAUDE.md` code table are step 11/19; tests import `src/`. **Wire** (`peer/common/message.dart`, JSON): `40` peerHello `{documentId, author, versionVector (b64), protocolVersion, capabilities?, capabilitiesComplete?, acceptsFragments?, auth?}` (an `OpeningMessage`), `41` peerState `{documentId, snapshot? (b64), changes: [b64]}`, `42` peerChange `{documentId, change (b64)}`; ping/pong/error/fragment are the shared `5`/`6`/`7`/`9`. `PeerProtocol` (`peer/common/protocol.dart`): `SAME_PEER_ID`, `PEER_REFUSED`, `refusalErrors` (+ `DOCUMENT_NOT_FOUND` and `Protocol.terminalErrors`); incompatibility reuses `UNSUPPORTED_CLIENT` / `UNSUPPORTED_PROTOCOL_VERSION`. **API** (`peer/client/`): `PeerAuthenticator` (`credentials({documentId, peerId})` → `auth` field, `accept({documentId, peerId, credentials})`; `false` or a throw refuses) + `NoPeerAuthenticator` (default); `PeerLink({connection, document, authenticator, capabilities, compressor, handshakeTimeout, pingInterval, pingTimeout, maxBufferSize, maxFrameSize, maxMessageSize})` with `open()` (once; `true` once the other peer is accepted), `close()`, `state` (`PeerLinkState` idle/opening/open/closed), `remotePeer`, `done`, `faults`/`lastFault`, `incompatibility`, `refusal` (the error sent or received that closed it). Author = `document.peerId`. **Hello**: `open()` subscribes, then sends the hello inside `HandshakeGate.perform`; the other peer's messages are handled one at a time behind the queued hello. Checks of the other hello, in order: newer version → `incompatibility` on self, close, nothing sent; older version → error + close; documentId → `DOCUMENT_NOT_FOUND`; same `PeerId` → `SAME_PEER_ID`; authenticator → `PEER_REFUSED`; capabilities `missingFrom(describeDataRequirements())` → `UNSUPPORTED_CLIENT` (D6: the receiver sets `incompatibility`, the sender closes only this link). Then `open`, gate succeeds, ping timer, `peerState` with what the other lacks. **Changes**: `document.localChanges` only (created, never ingested: no forwarding, D4); dropped before `open` (the `peerState` covers them). Incoming: state → `import(merge: true, pruneHistory: false)`, `ConcurrentSnapshotException` → `SyncFault` "…must not prune its history"; change → `applyChange`, a causal gap is left to the ping. **Ping**: every `pingInterval` with the version vector; any incoming frame is a sign of life, none for `pingTimeout` closes; a ping answers pong + `peerState` of `exportChangesNewerThan(vv)` (skipped while a previous state is still being sent). Fragments negotiated by `acceptsFragments`; a reassembly error → fault + `MESSAGE_TOO_LARGE` / `INVALID_MESSAGE` to the other, which reports a fault; a send failure (overflow, transport) closes the link. Tests: `test/src/peer/common/message_test.dart` (7), `test/src/peer/client/peer_link_test.dart` (29: converge from empty + live edits, diverged histories vs a reference doc (pinned ids), snapshot sent to a peer missing pruned changes, none to one holding them, snapshot sent when only the latest change is in the log, concurrent snapshots → fault on both, snapshot sent once per link, incompatible capabilities (B `incompatibility`, A closes only A–B, A–C converges), same `PeerId`, authenticator credentials / refusal / throw / credentials throw, large state through fragments with `maxBufferSize` 128 KiB, whole frames to a peer without fragments, over `maxMessageSize` → fault both sides, no forwarding, ping closes a gap, a gap change waits for the ping, hello timeout, ping timeout, newer / older version, terminal error received, other document, unreadable frames → faults, connection close, transport error, overflow closes, `open` once). Mutation: removing the once-per-link snapshot guard fails "sent once". Commands in `packages/core/crdt_lf_sync`: `fvm dart test` +555 all passed; `caffeinate -d -i fvm dart test -p chrome` +526 all passed; `fvm dart analyze --fatal-infos --fatal-warnings lib test` no issues; `fvm dart format --line-length 80 --set-exit-if-changed lib test` 0 changed (exit 0); coverage total 93.1% (3176/3412), `peer_link.dart` 216/221, `message.dart` 77/77, `peer_authenticator.dart` 3/3. | **D10 reading:** "snapshot only when the other lacks changes this side pruned" is checked as "the other's version vector does not cover the snapshot's": whether the log still holds those changes cannot be told (a change written after a prune has empty deps; a deps-based rule was tried and silently diverged, see the test "sends the snapshot even when its latest changes are in the log"). So a snapshot taken with `pruneHistory: false` is sent too. **Pruning hazard (open):** after a failed snapshot merge, later changes of the pruned peer still apply (their deps do not name the pruned ones), so the receiver holds part of the other's text, with only the fault to tell; same root as D10's "do not use `compactAfter`". Anti-entropy resends what a ping's version vector lacks; a state is skipped only while one is still in the queue, so a ping that crosses a large answer on the wire can trigger one duplicate (dedup on import). The hello is sent once (no retry); step 11 redials. `PeerLink` takes no `messageCodec` (no plugins, D11). The link listens from `open()`, so a broadcast `TransportConnection` must call it at once. No test file for `peer_authenticator.dart` / `protocol.dart` (interface + constants, covered by the link tests). |
| 2026-12-07 | 11 | New in `crdt_lf_sync/lib/src/peer/client/`: `peer_connector.dart` (`PeerConnector`: `dial(PeerId)` → `TransportConnection` (throws when it cannot), `incoming` (`Stream<IncomingPeerConnection{peerId, connection}>`, listened once), `close()`; contract: a connection keeps the frames that arrive before `incoming` is listened to) and `transport_peer_client.dart` (`TransportPeerClient implements CRDTSyncClient`, no plugins: `({required document, required SignalingChannel signaling, required PeerConnector connector, authenticator, capabilities, compressor, handshakeTimeout, pingInterval, pingTimeout, dialTimeout, reconnectBaseDelay, reconnectMaxDelay, reconnectJitter, maxBufferSize, maxFrameSize, maxMessageSize})`, the link parameters go to each `PeerLink`; `maxFrameSize` checked in the constructor; members: the 9 of `CRDTSyncClient` + `peersValue` / `peers` (peers with an open link)). `PeerProtocol` gains `reconnectBaseDelay` 500 ms, `reconnectMaxDelay` 10 s, `reconnectJitter` 250 ms, `dialTimeout` 20 s. New `lib/peer.dart` (client, link, authenticator, connector, peer messages + protocol, `SignalingChannel`, `common`, status / fault / incompatibility / `CRDTSyncClient`); row in `barrel_portability_test.dart`; module row `peer: {common, signaling}` already there (used now). **Behavior:** `connect()` listens once to the signaling peer events + status and to `connector.incoming`, joins room = `documentId` as `document.peerId`; status mirrors the signaling channel (D9, `connected` also alone). Own presence set from the events (and `signaling.peers` after the join, deduped). Lower `PeerId` dials (D4): on `joined(p)` it closes any link to `p` (stale: earlier stay) and dials; an incoming connection from a higher peer, from itself, or while disconnected is closed at once; an incoming one from a lower peer is accepted even before signaling lists it, and replaces any link to that peer (newest wins). One slot per peer with a generation counter: a dial that resolves stale is closed. Redial (own bounded backoff, `backoffDelay`, not `ConnectionLifecycle`: `PeerLink` does hello / ping itself) after a failed or timed-out dial or a closed link, only by the dialer and only while the peer is in the room; a `left` cancels the pending redial; no redial after a refusal or an incompatibility (until the peer joins again). A `left` does not close an open link (it ends by itself; a signaling outage keeps the data links). `incompatibility` = first link incompatibility, or the signaling refusal on `unsupported`; status unchanged (D6). Link faults forwarded to `faults` / `lastFault`; a link whose hello names another peer than the connector said is closed with a fault. `disconnect()` closes the links, then leaves. `dispose()` (sync, idempotent): links (awaits `done`), connector, signaling `close()`, then `peers` / status (`disconnected`) / streams closed; `connect()` after it throws `StateError` `[TransportPeerClient]`. **Partial mesh (D4 holds, no forwarding):** A–B and B–C linked, A–C missing: A's change goes to B (local change, direct link); C's ping carries C's version vector, B answers with `exportChangesNewerThan` — every change B holds, A's included — so it reaches C within one `pingInterval`. Test helper `test/src/utils/in_memory_peer_network.dart` (`InMemoryPeerNetwork`: `connectorFor`, `block`, `hang` / `unhang`, `cut`, `pipes`, `dialsBetween`, `openBetween`; `BufferedConnection` over `InMemoryConnection`). Tests `test/src/peer/client/transport_peer_client_test.dart` (21, real `SignalingHost` + `TransportSignalingClient` over the in-memory transport, pinned ids): alone connected; 3 and 8 peers converge to the reference text, one open connection per pair, no dial from the higher peer, live edit; late joiner; leave and come back (both dial directions); offline edits on reconnect; partial mesh through the ping; cut link redialed by the lower peer; a left peer is not dialed again; a link outlives a signaling outage and is not redialed then; re-join replaces the stale link; higher-peer connection closed at once; hello naming another peer → fault; hung dial times out and is retried; incompatible peer (B `incompatibility`, status still connected, A–C sync, no second dial); link fault reaches the client; unsupported signaling → incompatibility; dispose order (`connector (open links: 0)`, `signaling`, 3 streams done); `maxFrameSize` check; `CRDTReplica<TransportPeerClient>` with `InMemoryStorageBackend`: restore + catch up. Mutation checks (each fails one test): accept from a higher peer, no redial after close, redial without presence, `left` keeps the redial timer, redial after refusal, no dial timeout, keep the stale link on re-join. Commands in `packages/core/crdt_lf_sync`: `fvm dart test` +577 all passed; `caffeinate -d -i fvm dart test -p chrome` +547 all passed; `fvm dart analyze --fatal-infos --fatal-warnings lib test` no issues; `fvm dart format --line-length 80 --set-exit-if-changed lib test` 0 changed; coverage 93.5% (3363/3598), `transport_peer_client.dart` 182/185 (a hung dial that completes after its timeout, a dial that resolves stale), `peer_connector.dart` 1/1. Flakiness: new file 10× VM, 5× chrome, and peer + signaling + sync + relay tests 3× with `-j 8`: all passed. | The connector contract asks the connection to buffer frames until listened (in-memory and WebRTC both deliver on broadcast streams; step 15's DataChannel connection must buffer). A re-join or a signaling blip of a peer costs one redial + hello (cannot tell them apart). A peer in the room that cannot be reached is dialed forever at `reconnectMaxDelay` (no attempt limit). An incoming connection from a lower peer that never joined the room is accepted (the connector/signaling vouches for it; `PeerAuthenticator` is the gate). `crdt_lf_sync` `CLAUDE.md` (`peer.dart` entry point) and dartdoc / docs: step 19. Tests of `crdt_socket_sync` and the server adapters not run (additive change, `peer.dart` not re-exported, D15). |
| 2026-12-07 | 12 | Phase B gate (`58cec147..HEAD`). Coverage first run (VM, root `CLAUDE.md` commands, old `coverage/` removed): 93.5% (3363/3598); the clear gap was `TransportPeerClient._dial`: a dial that resolves after its timeout, or after the slot went stale / `disconnect()`, was never closed in a test (a leaked connection, a peer connection on WebRTC). Added in `test/src/peer/client/transport_peer_client_test.dart` a `_HeldConnector` (dials complete when the test says) and 2 tests: "a dial that completes after its timeout is closed", "a dial that completes after disconnect is closed"; mutation: removing each `close` fails its test. No lib change. Commands: `crdt_lf_sync` `fvm dart test` +579, `caffeinate -d -i fvm dart test -p chrome` +549, all passed; coverage 93.5% (3365/3598, min 90); phase B files: `signaling/common/message.dart` 99/99, `signaling/client/transport_signaling_client.dart` 156/157, `signaling/client/signaling_channel.dart` 7/13, `signaling/server/signaling_host.dart` 131/134, `peer/common/message.dart` 77/77, `peer/client/peer_link.dart` 216/221, `peer/client/transport_peer_client.dart` 184/185, `peer/client/peer_authenticator.dart` 3/3, `peer/client/peer_connector.dart` 1/1, `common/client/replica.dart` 33/33, `common/client/handshake_gate.dart` 26/26, `common/client/client.dart` 56/57 (`sync_client.dart`, both `protocol.dart`: no executable lines). Dependents, all passed: socket `fvm dart test` +22, chrome +5, `example/` +8, `client_example/` `fvm flutter test` +1; dart_frog +8, chrome +1, `example/` +6, `relay_example/` +2; serverpod +9, chrome +1, `example/` +6, `relay_example/` +2; `crdt_lf_recipes` `fvm flutter test` +41; greyhound client `fvm flutter test` +114 ~1 (skipped e2e), server_dart_frog +1, server_serverpod +1. `melos run format` exit 0 (31 packages, 0 changed); `melos run analyze` exit 0 (31 "No issues found"); `add_license_check` exit 0. | Left uncovered on purpose (no clear behavior, or not reachable with a real document): `peer_link.dart` the catch-all fault of the message handler, an import failure other than `ConcurrentSnapshotException`, an `applyChange` failure other than a causal gap; `transport_peer_client.dart` a late dial that fails after its timeout (`onError`); `signaling_channel.dart` `==` / `hashCode` / `toString` of the value types; `signaling_host.dart` log labels. Not run: `recipes_check` (not asked for this gate). |
