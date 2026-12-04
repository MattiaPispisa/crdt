# Plan — issue 153: split `crdt_socket_sync` into `crdt_lf_sync` + `crdt_socket_sync`

Issue: https://github.com/MattiaPispisa/crdt/issues/153

## How to use this file

- A new conversation reads this whole file first. Every decision is already
  taken (see "Decisions"). Do not re-open a decision. If a step shows that a
  decision cannot work, stop and ask the user.
- Work the steps in order. After each step, add a line to the "Progress log"
  (date, step, result, open points) and update "Shared memory" when you learn
  something the next step needs.
- This file is temporary. Step 12 deletes it before the merge.
- Commit, push or open a PR only when the user asks.

## Goal

A new package, `crdt_lf_sync` (`packages/core/crdt_lf_sync/`), holds the
transport-independent sync: protocol, messages, codecs, plugins, hosts,
registries, relay store, sync managers, `CRDTReplica`, and two new clients
that take a `TransportConnector`. It has no `web_socket_channel` and no
`dart:io`. `crdt_socket_sync` depends on it and keeps only the WebSocket
part. Users of `crdt_socket_sync` see no change.

Out of scope: peer-to-peer itself (signaling, WebRTC, new message types,
new topology). See "Peer-to-peer notes": 153 must only keep those doors open.

## Decisions (final)

| Topic | Decision |
| --- | --- |
| New client names | `TransportClient` (server–client) and `TransportRelayClient` (relay). |
| Their constructors | Main: `TransportClient({required TransportConnector connector, ...})`. Test: `TransportClient.test({required Transport Function() transportFactory, ...})`, same as the `.test` convention of today. `TransportRelayClient.test` also takes `Random? random`. The other parameters are the ones `WebSocketClient` / `WebSocketRelayClient` take today, minus `url`. |
| Thin WebSocket clients | `WebSocketClient extends TransportClient`, `WebSocketRelayClient extends TransportRelayClient`. They keep `url`, both constructors and every parameter, and pass `WebSocketChannelConnector(url)` (or the test `transportFactory`) to `super`. |
| Symbol sets | Each of the 9 libraries of `crdt_socket_sync` exports a **superset** of its 0.10.2 symbols: nothing removed, same types. The new clients appear in `client.dart` / `relay_client.dart` (and so in `web_socket_*client.dart`). No `hide`. |
| Shared client lifecycle | Step 7, after the move: extract what the two clients share (connect, disconnect, ping, send, transport errors, reconnect skeleton) into one private component in `crdt_lf_sync`. Internal only: no new public API. |
| Versions | `crdt_lf_sync` 0.1.0 (new). `crdt_socket_sync` 0.10.3. `crdt_socket_sync_serverpod` 0.2.0, with a CHANGELOG note: "if you also import `crdt_socket_sync`, use `>=0.10.3`". `crdt_socket_sync_dart_frog` 0.1.1. CHANGELOG dates are `--`. Do not run `update_references`. |
| CI coverage | `crdt_lf_sync`: `min_coverage: 90`. `crdt_socket_sync`: stays 85. |
| Issue templates | Reuse the `[sync]` templates (`crdt_socket_sync_bug.yml`, `crdt_socket_sync_en.yml`): add a required "Package" dropdown (`crdt_lf_sync`, `crdt_socket_sync`). No new label. |
| README of `crdt_lf_sync` | No quick start and no new recipe. Short README: features, who it is for, links to the docs pages "Custom transport" and "Sync". |
| Docs site | Minimal: `packages.mdx` (table + graph), `introduction.mdx`, the "Imports" section of `connectors/sync/index.mdx`, and `connectors/sync/custom-transport.mdx` (client side + imports from `crdt_lf_sync`). Other pages stay on `crdt_socket_sync`. No migration page (non-breaking). |
| API check | A throwaway script with `package:analyzer`, outside the repo. It prints "library → exported names" for the 9 libraries at `main` (baseline) and after the change. Compare the two. Nothing is committed. |
| End-to-end tests | `test/src/web_socket_test.dart` and `test/src/relay/web_socket_relay_test.dart` are ported to `crdt_lf_sync` over an in-memory `TransportConnection` pair (a test helper). `crdt_socket_sync` keeps a short WebSocket test per mode: connect, one change round trip, reconnect. |
| Where to work | Worktree `.claude/worktrees/issues-153`, branch `issues/153` from `main`. |
| Apps, recipes, examples | Unchanged. They import `crdt_socket_sync` and act as the non-breaking check. |
| Main barrel | `crdt_lf_sync` has no `lib/crdt_lf_sync.dart`, like `crdt_socket_sync` today. Libraries: `client.dart`, `server.dart`, `relay_client.dart`, `relay_server.dart`, `replica.dart`. |
| Host tests in `web_socket_server_test.dart` | (user, after step 3) The cases that test host behavior, not WebSocket (out of sync on a not-ready change, snapshot/prune once clients are aligned, broadcast survives one failing client, every session closes on stop, and the like) move with `git mv`-style moves (cut, not copy) into the `crdt_lf_sync` host tests (`document_session_host_test.dart` / `session_host_test.dart`) over `FakeTransportConnection`. `web_socket_server_test.dart` keeps only the WebSocket / `dart:io` cases. Done in step 4. |
| `CLAUDE.md` files | (user, after step 3) They are gitignored. Step 8 writes the new and changed `CLAUDE.md` files in the main checkout (`/Users/mattiapispisa/Documents/code/dart/my_projects/crdt`), local only, not committed. |

## Shared memory

### State of `crdt_socket_sync` at the start (main @ 4cc49233, 0.10.2+1)

- Deps: `crdt_lf ^5.2.0`, `crdt_lf_persistence ^0.2.0`, `hlc_dart ^1.0.0`,
  `meta`, `web_socket_channel ^3.0.0`. Lint: `include: package:ws_lint/dart.yaml`
  (it turns on `implementation_imports`, so a package can only import the
  public libraries of another one).
- 9 libraries in `lib/`. `server.dart` and `relay_server.dart` export
  `WebSocketChannelConnection` (the only `web_socket_channel` symbol they
  reach). `web_socket_server.dart` / `web_socket_relay_server.dart` re-export
  `server.dart` / `relay_server.dart` plus the `dart:io` host.
  `web_socket_relay_client.dart` re-exports `relay_client.dart`.
  `web_socket_client.dart` lists its exports by hand (same as `client.dart` +
  `web_socket_client.dart` src file).
- Files that import `web_socket_channel` or `dart:io` (they stay in
  `crdt_socket_sync`):
  - `lib/src/common/client/web_socket/channel_connector.dart` (`WebSocketChannelConnector`)
  - `lib/src/common/common/web_socket_channel_connection.dart` (`WebSocketChannelConnection`)
  - `lib/src/common/server/web_socket/io_connection.dart`, `io_host.dart`, `transformer.dart`
  - `lib/src/server_client/server/web_socket_server.dart`
  - `lib/src/relay/server/web_socket_relay_server.dart`
- The two clients hold all the client logic and differ from a transport
  client only in `url` and in the default `_transportFactory`
  (`() => Transport.create(WebSocketChannelConnector(url))`):
  - `lib/src/server_client/client/web_socket_client.dart` (672 lines)
  - `lib/src/relay/client/web_socket_relay_client.dart` (739 lines)
  - They share ~80% of the code: `connect`, `_retryFailedConnect`,
    `disconnect`, `sendMessage`, `_handleIncomingData`,
    `_handleTransportError`, `_attemptReconnect`, ping timer, `_sendPing`,
    `_handlePongMessage`, `_handlePingMessage`, `dispose`. They differ in:
    handshake vs relay join/welcome, message dispatch, reconnect policy
    (fixed `Protocol.reconnectInterval` up to `Protocol.maxReconnectAttempts`
    vs exponential backoff + jitter, unbounded by default), sync manager.
  - Error and assert texts start with `[WebSocketClient]` /
    `[WebSocketRelayClient]`. In the core clients use `[TransportClient]` /
    `[TransportRelayClient]` as fixed strings. Never `runtimeType`
    (dart2js minifies it).
- `lib/src/common/common/utils.dart` holds `generateSessionId`,
  `tryCatchIgnore` and `frameToBytes`. It is not exported. `frameToBytes` is
  used only by the two WebSocket connections: it moves to `crdt_socket_sync`
  (new file `lib/src/common/common/frame.dart`). The rest moves to
  `crdt_lf_sync`.
- The WebSocket files need from the core only public symbols
  (`TransportConnection`, `TransportConnector`, `Transport`,
  `SessionHostServer`, `ClientSession`, `DocumentSessionHost`,
  `DocumentClientSession`, `RelaySessionHost`, `RelayClientSession`,
  `RelayStore`, …) plus `frameToBytes`. Check each one is exported by a
  `crdt_lf_sync` library; `HandshakeGate` is not exported, and only the core
  clients use it.
- Server side is already transport-free: `SessionHostServer.acceptConnection(TransportConnection)`
  (`lib/src/common/server/session_host.dart:220`), and `IoWebSocketHost` is a
  mixin on top. Docs: `docs/docs/connectors/sync/custom-transport.mdx`.
- `Transport.create(connector)` connects lazily on the first `send`
  (`lib/src/common/common/transporter.dart`). The contract keeps message
  boundaries: one `send` = one `incoming` event.
- Test guard: `test/src/common/server/barrel_portability_test.dart` walks the
  imports of `server.dart` / `relay_server.dart` and fails on `dart:io`.
- Tests that use `.test` constructors with fake transports:
  `web_socket_client_test.dart`, `web_socket_client_timers_test.dart`,
  `web_socket_relay_client_test.dart`, `web_socket_relay_client_timers_test.dart`.
  The two big end-to-end files use **mocked** `dart:io` (`test/src/utils/stub.dart`:
  `MockHttpServer`, `MockWebSocket`, `MockTransportConnector`) through
  `WebSocketServer.test` + `WebSocketClient.test`.
  `test/src/common/event_test.dart` imports `web_socket_server.dart` (switch
  to `server.dart`). `test/src/common/server/session_host_test.dart` imports
  `dart:io` (check why when moving; keep `@TestOn('vm')` if needed).
  `test/src/utils/fake_connection.dart` has `FakeTransportConnection`.

### Who uses `crdt_socket_sync` (all must stay green, unchanged)

- `packages/adapters/sync/serverpod` (lib uses only `server.dart` /
  `relay_server.dart`, has its own `RelicWebSocketConnection`; tests use
  `WebSocketChannel` from its dev dependency). Its `example/` and
  `relay_example/` use `web_socket_client.dart` / `web_socket_relay_client.dart`
  → they keep `crdt_socket_sync`.
- `packages/adapters/sync/dart_frog` (uses `WebSocketChannelConnection` in
  `lib/src/common/web_socket_handler.dart`; `lib/sync.dart` imports
  `web_socket_server.dart` but uses only `server.dart` symbols, and
  re-exports `WebSocketChannelConnection` from `server.dart`). Plus its two
  examples.
- `packages/_internal/crdt_lf_recipes` (`web_socket_*`, `replica.dart`, `client.dart`).
- `apps/greyhound_markdown/client`, `server_dart_frog`, `server_serverpod`.
  The TypeScript relay in `apps/greyhound_markdown/server/` is not touched:
  the wire format does not change.
- `packages/core/crdt_socket_sync/example` and `client_example`.

### Notes from step 1

- `CLAUDE.md` files are gitignored (root `.gitignore:180`): the worktree has
  none. Read them from the main checkout. Step 8 writes the new and changed
  `CLAUDE.md` files there (they are local only, nothing to commit), or asks
  the user where.
- `crdt_lf_sync` skeleton: `pubspec.yaml`, `pubspec.lock`,
  `pubspec_overrides.yaml` (melos: `crdt_lf`, `crdt_lf_persistence`,
  `hlc_dart`, `persistence_conformance`), `analysis_options.yaml`, `LICENSE`,
  `CHANGELOG.md` (`0.1.0`, date `--`, "First release." placeholder: step 10
  writes the bullet), `README.md` placeholder. No `lib/`, `test/`,
  `example/` or `devtools_options.yaml` yet.

### Notes from step 2

- `crdt_lf_sync/lib`: 61 `git mv`ed files under `src/` (59 same path + the
  two renamed clients) and 5 new libraries (copies of the old ones, without
  the `web_socket_channel_connection.dart` export; `client.dart` +
  `transport_client.dart`, `relay_client.dart` + `transport_relay_client.dart`).
  Its only external imports: `crdt_lf`, `crdt_lf_persistence`, `meta`,
  `dart:async|collection|convert|math`.
- `TransportClient`: main constructor takes `required TransportConnector
  connector` (first parameter) and builds `_transportFactory =
  () => Transport.create(connector)`; `.test` is today's `.test` minus `url`.
  `TransportRelayClient`: the private `_` constructor now takes a non-null
  `transportFactory`; the main one passes `() => Transport.create(connector)`.
  Error/assert texts now start with `[TransportClient]` /
  `[TransportRelayClient]` (no test asserts on the old text: checked with
  grep).
- Left in `crdt_socket_sync/lib` (broken until step 4: it still imports
  `package:crdt_socket_sync/src/…` paths that moved): the 9 libraries
  (untouched), the 7 WebSocket/`dart:io` src files (untouched, their
  imports point to moved files and to `utils.dart` for `frameToBytes`), and
  the new `lib/src/common/common/frame.dart` (`frameToBytes`, not imported
  yet). The thin `web_socket_client.dart` / `web_socket_relay_client.dart`
  src files do not exist yet (step 4 writes them at the old paths).
- `implementation_imports` check (done ahead for step 4): the 7 WebSocket
  files need only exported symbols (`TransportConnector`,
  `TransportConnection`, `Transport`, `SessionHostServer` + its `@protected`
  members, `ClientSession`, `DocumentSessionHost`, `DocumentClientSession`,
  `RelaySessionHost`, `RelayClientSession`, `RelayStore`), plus
  `frameToBytes` (now in `frame.dart`). Nothing new to export.
- For step 10 (texts still about WebSocket in `crdt_lf_sync`): class docs of
  both clients ("implementation using web socket"), "The WebSocket transport
  preserves message boundaries" in both clients, the `{@template
  web_socket_relay_client}` name, the library docs ("CRDT Socket Sync"),
  `WebSocketClient` in the code sample of `src/common/client/replica.dart`,
  `WebSocketServer` / `WebSocketRelayServer` / `dart:io` in the docs of
  `document_session_host.dart`, `relay_session_host.dart`,
  `session_host.dart` (and the assert text `(see IoWebSocketHost)` there).

### Notes from step 3

- `crdt_lf_sync/test` (same relative paths as before): 44 `git mv`ed files,
  38 tests and 6 helpers (`awareness.dart`, `fake_connection.dart`,
  `mock_handler.dart`, `mock_operation.dart`, `mock_relay_client.dart`,
  `mock_socket_client.dart`). The 4 client tests are renamed `web_socket_*`
  → `transport_*`, `url:` dropped, classes switched to `TransportClient` /
  `TransportRelayClient`. `utils_test.dart` moved
  without its `frameToBytes` group: that group is now
  `crdt_socket_sync/test/src/common/frame_test.dart` (new file, imports
  `src/common/common/frame.dart`).
- `hlc_dart: ^1.0.0` added to `crdt_lf_sync` **dev** dependencies: 4 moved
  tests import `package:hlc_dart/hlc_dart.dart` (`crdt_lf` does not re-export
  it). Lockfile: one line changed (`direct overridden` → dev).
- `@TestOn('vm')` dropped from `common/event_test.dart`,
  `server_client/server/document_session_host_test.dart`,
  `relay/server/relay_session_host_test.dart` (they now import the portable
  `server.dart` / `relay_server.dart`; green on chrome). Still VM only:
  `common/server/session_host_test.dart` (throws `SocketException`) and
  `test/barrel_portability_test.dart` (reads files).
- **In-memory transport** (`test/src/utils/in_memory_transport.dart`), the
  base for P2P tests:
  - `InMemoryLink({onLocalSend, onRemoteSend})`: two linked
    `InMemoryConnection`s, `local` (the dialing side) and `remote` (handed to
    the acceptor). `send` on one end = one `incoming` event on the other
    (broadcast controllers, async delivery, message boundaries kept);
    `onSend` taps every frame an end sends. `close()` on either end ends
    both (`isConnected` false, both `incoming` streams done), like a peer
    hang-up. `breakLink([error])` puts an error on `local.incoming` and keeps
    the link open (the old `MockWebSocket.simulateError`). `drop()` closes
    the link. `InMemoryConnection.receive(bytes)` / `receiveError(e)`
    inject a raw frame / error into that end's `incoming` (no tap).
  - `InMemoryConnector({required accept, onLocalSend, onRemoteSend})`
    implements `TransportConnector`: each `connect()` makes a new
    `InMemoryLink`, adds it to `links`, calls `accept(link.remote)` (pass
    `host.acceptConnection`), returns `link.local`. `reachable = false`
    makes `connect()` throw `StateError`. `goOffline()` = `reachable =
    false` + `lastLink.drop()` (the old `simulateDisconnection`).
  - The e2e ports use the **main** constructors
    (`TransportClient(connector: …)`, `TransportRelayClient(connector: …)`),
    which is what covers them; `.test` stays for the fake-transport tests.
- Behavior difference from the mocked `dart:io` setup, no assertion changed:
  every reconnect opens a new link, so the server gets a **new session**
  (the old mock reused the same server socket and session). The old
  session ends when the client closes its transport on the next
  `connect()`. The "socket count + 1" assertions became "`connector.links`
  + 1" checks after `connect()`.
- Coverage moved out with `crdt_socket_sync/test/src/server_client/server/web_socket_server_test.dart`
  (stays there per step 4): out-of-sync events (`document_session_host.dart`
  115–121, 275–292), broadcast to healthy clients when one send fails
  (`session_host.dart` 424–429), registry close error (89–92), the missing
  transport hooks (180–187). Not re-added (total is ≥ 90 without them). See
  the open point in the progress log.

### Notes from step 4

- `crdt_socket_sync` 0.10.3 deps: `crdt_lf`, `crdt_lf_sync`, `meta`,
  `web_socket_channel`. Dropped: `crdt_lf_persistence`, `hlc_dart` (deps),
  `fake_async`, `persistence_conformance` (dev; no test uses them).
- Thin clients: `lib/src/server_client/client/web_socket_client.dart`,
  `lib/src/relay/client/web_socket_relay_client.dart`, all super parameters,
  `super(connector: WebSocketChannelConnector(url))` / `super.test()`.
  Their dartdoc is a one-line placeholder (`[TransportClient] over a
  WebSocket.`, `Constructor`, `Constructor for testing`): step 10 writes it
  (the reconnect-policy text and `{@template web_socket_relay_client}` now
  live only on the transport clients).
- WebSocket src files import only public libraries:
  `package:crdt_lf_sync/client.dart` (channel connection, connector),
  `server.dart` (io connection, io host, `WebSocketServer`),
  `relay_server.dart` (`WebSocketRelayServer`), plus `frame.dart`. No symbol
  was missing.
- API script (early, for step 5): `cut -f1,2` diff vs baseline = only 4
  added lines: `TransportClient` in `client.dart` and `web_socket_client.dart`,
  `TransportRelayClient` in `relay_client.dart` and
  `web_socket_relay_client.dart`. The 9 names still defined in
  `crdt_socket_sync` keep their defining URI.
- Tests left in `crdt_socket_sync` (22 VM, 5 chrome): `frame_test`,
  `channel_connector_test`, `barrel_portability_test` (unchanged),
  `web_socket_server_test` (WebSocket cases only + new "400 on a non-upgrade
  request"), `web_socket_test` (connect; one change round trip; reconnect
  after a socket error; + one real loopback round trip),
  `relay/web_socket_relay_test` (two clients converge; unacked changes
  survive a reconnect; + one real loopback round trip). The real loopback
  tests (`HttpServer.bind(loopbackIPv4, 0)`, main constructors) were added
  because the package now holds only the WebSocket files, whose real
  `dart:io` / `web_socket_channel` paths no test reached (70.0% without them).
- `web_socket_server_test` cases moved to
  `crdt_lf_sync/.../document_session_host_test.dart`: out of sync on a
  causally-not-ready change, broadcast survives a failing client (local
  `_FailingConnection extends FakeTransportConnection`). Cut without a new
  copy, because `crdt_lf_sync` already has the same case: multiple clients
  (handshake test), incoming change rebroadcast, snapshot + prune when
  aligned, no snapshot while a client is behind (document host tests), close
  every session on stop (`session_host_test`). Coverage of
  `document_session_host.dart` (79/94) and `session_host.dart` (147/166) is
  back to the step 0 numbers.
- The first `melos bootstrap` after the pubspec change failed on
  `crdt_socket_sync` ("Failed to install"); `fvm dart pub get` in the package
  and a second bootstrap succeeded. Expect it again after the next pubspec
  changes (step 6).

### Notes from step 5

- API outputs of step 5 in `/tmp/issue153_api/`: `after_step5.txt`,
  `after5_serverpod.txt`, `after5_dart_frog.txt`. To compare the defining
  URIs of moved names, normalize both prefixes:
  `diff <(sed 's#package:crdt_socket_sync/src/#SRC/#' baseline.txt) <(sed -e 's#package:crdt_lf_sync/src/#SRC/#' -e 's#package:crdt_socket_sync/src/#SRC/#' after_step5.txt)`
  → only the 4 `Transport*Client` lines. Every moved name kept its `src/`
  path (only the package changed).
- Step 6 baseline for the adapters: before step 6, the adapters'
  `sync.dart` / `relay.dart` already match `baseline_*.txt` (name + kind, and
  normalized defining URI).
- Dependent runs: scripts and logs in `/tmp/issue153_step5/`. Each dependent
  resolves `crdt_socket_sync` and `crdt_lf_sync` from the worktree
  (`.dart_tool/package_config.json`).

### Notes from step 6

- `crdt_socket_sync_serverpod` 0.2.0: deps `crdt_lf_sync ^0.1.0`,
  `serverpod`; dev deps `crdt_lf`, `test`, `web_socket_channel`, `ws_lint`.
  No `crdt_socket_sync` dependency at all (not even dev): the 3 tests that
  imported it (`test/src/common/web_socket_upgrade_test.dart`,
  `test/src/sync/route_test.dart`, `test/src/relay/route_test.dart`) now
  import `package:crdt_lf_sync/server.dart` / `relay_server.dart` (only the
  import line changed). Melos dropped the `crdt_socket_sync` override from
  its `pubspec_overrides.yaml` (tracked file). Its examples and
  `apps/greyhound_markdown/server_serverpod` keep `crdt_socket_sync`.
- Step 10 CHANGELOG of serverpod: `web_socket_channel` is still a
  transitive runtime dependency (`serverpod` → `relic_core` →
  `web_socket_channel`, see `fvm dart pub deps --no-dev`). Do not write "no
  longer pulls `web_socket_channel`"; write "no longer depends on
  `crdt_socket_sync`".
- API outputs: `/tmp/issue153_api/after6_serverpod.txt`,
  `after6_dart_frog.txt`, `after6b_serverpod.txt` (after the follow-up,
  identical to `after6_serverpod.txt`).

### Notes from step 7 (shared client lifecycle = base of the P2P link)

- Component: `LinkDriver` in `crdt_lf_sync/lib/src/common/client/link_driver.dart`.
  Not exported by any library (like `HandshakeGate`); no `@protected`, no
  inheritance. Each client holds it as `late final LinkDriver _link`, built in
  the constructor body (it needs `this`, like `_syncManager`). Both clients now
  have one private generative constructor `_` (`TransportClient` too: its main
  and `.test` constructors redirect to it, same parameters and types).
- Constructor inputs (all `required` unless noted):
  - `name`: the `[name]` prefix of the assert texts (`TransportClient` /
    `TransportRelayClient`, fixed strings).
  - `client` (`CRDTSocketClient`): read only, for `connectionStatusValue`,
    `isUnsupported`, `plugins` (`onConnected` / `onDisconnected`).
  - `handshake` (the client's `HandshakeGate`) and `updateStatus` (tear-off of
    `updateConnectionStatus`): the two `@protected` members, handed over by
    the client itself.
  - `transportFactory`, `codec` (`CompressedCodec<Message>`, built by the
    client with its own default JSON codec), `pingInterval`, `pingTimeout`,
    `maxBufferSize`.
  - `openingType`: the one type (besides pong) that may be sent before the
    handshake completes (`MessageType.handshakeRequest` /
    `RelayMessageType.relayHello`).
  - `open`: `Future<bool> Function()`, the opening exchange
    (`_performHandshake` / `_performJoin`).
  - `reconnect`: `Future<bool> Function()`, what the reconnect loop calls.
    Each client passes its own `connect` tear-off, so a subclass that
    overrides `connect` still sees every reconnect (as at `main`).
  - `ping`: `Future<void> Function()`, builds and sends one ping through the
    client's `sendMessage` (with / without version vector). The driver owns
    the timer and the pong-timeout check.
  - `reconnectDelay`: `Duration Function(int attempts)` (fixed
    `Protocol.reconnectInterval` / `RelayProtocol.reconnectDelay` with the
    client's backoff fields), `maxReconnectAttempts`: `int?`
    (`Protocol.maxReconnectAttempts` / the relay field, `null` = forever).
  - `onConnectionLost` (optional): runs on `disconnect` (after the "no
    transport" check) and on every transport error (after the handshake
    reset). Relay: `_syncManager.onConnectionLost`; server–client: none.
- Owns: transport, outbound queue, messages controller, reconnect counters,
  `_wantsConnection`, connect generation, ping timer, `_lastPongAt`, and
  `sessionId` (public mutable field: the client sets it on the
  handshake response / welcome, `disconnect` clears it).
- Methods: `connect()`, `disconnect()`, `send(message, {required
  attemptReconnect})`, `recordPong()`, `dispose()` (closes `messages`),
  `messages` getter. Private: incoming frame decode, transport error,
  reconnect loop, ping timer.
- The clients keep: constructors, `document` / `author`, sync manager,
  `messages.listen(_handleMessage)` and the whole dispatch (incl. the pong
  reply to a ping), opening frame, ping message, reconnect delay policy,
  `sendChange` / `requestSync`, `dispose` order (disconnect, plugins,
  `closeClientStreams`, `_link.dispose()`, sync manager). `connect`,
  `disconnect`, `sendMessage` are one-line delegations.
- For P2P: a per-link driver can reuse it as is with its own `open` /
  `ping` / `reconnectDelay`. It still takes one `CRDTSocketClient` (status
  and plugins are the client's): N links on one client need per-link status
  and plugin calls, a change for the P2P issue.
- Virtual calls kept as at `main`: the reconnect calls the client's
  `connect` (callback above); `dispose` calls the client's `disconnect`;
  ping, pong reply and handshake send go through the client's
  `sendMessage`; `updateStatus` is a tear-off (dispatches to an override).
  `handshake` is read once, when the client builds the driver.
- No own test file: every line the client tests leave uncovered in
  `link_driver.dart` (100, 219–220, 286, 290–291, 294: joining an in-flight
  handshake, the two encode/decode asserts) was uncovered in **both** clients
  before the step. The union of the two clients' tests covers the rest.

### Notes from step 8

- CI `if:` beyond the plan list (skill rule: every dependency, direct or
  not, tests included): `crdt_lf_sync` also has `persistence_conformance`
  (its tests import it, like the `crdt_lf_persistence` job);
  `crdt_socket_sync` also has `crdt_lf_persistence` (now transitive through
  `crdt_lf_sync`; the old `crdt_socket_sync/CLAUDE.md` gotcha "the CI job
  does not start when only `crdt_lf_persistence` changes" is gone with it).
  `crdt_socket_sync_serverpod` keeps `crdt_socket_sync` in its `if:`
  (harmless; its examples still use it).
- Issue templates: the two `[sync]` templates also got a new
  `description:` ("… for crdt_lf_sync or crdt_socket_sync"); name, title
  and label unchanged.
- `CLAUDE.md` files written in the main checkout (local only). Besides the
  planned ones, stale facts fixed in `crdt_lf_persistence`,
  `persistence_conformance`, `dart_frog` and `apps/greyhound_markdown`
  `CLAUDE.md`; `triage-enhancement` skill: the "no third-party dependency"
  rule now names `crdt_lf_sync` too.
- For step 10 / the TS relay (not touched): the "Keep in sync with" header
  of `apps/greyhound_markdown/server/src/protocol.ts` still names
  `packages/crdt_socket_sync/lib/src/...` (stale since the
  `packages/core` move, and the files now live in `crdt_lf_sync`).
- Root `CLAUDE.md` names `factory_example`, which is not a package
  (`packages/_internal/shared_examples_infrastructure`, and it does not
  depend on `crdt_socket_sync`). Pre-existing, left as is.
- `scripts/update_references.dart` needs no change: it finds
  `crdt_lf_sync` from its pubspec (core group, after `_first`).

### Notes from step 9

- Docs pages changed: `packages.mdx` (row + graph), `introduction.mdx` (one
  row), `connectors/sync/index.mdx` ("Imports": a `crdt_lf_sync` block),
  `connectors/sync/custom-transport.mdx` (intro, portability paragraph, new
  section "A client on your own transport", anchor
  `#a-client-on-your-own-transport`). No recipe, no `<RecipeSnippet>`.
- The new section links the dartdoc of `TransportClient` /
  `TransportRelayClient` on pub.dev (`crdt_lf_sync/latest/client/…`,
  `…/relay_client/…`): they 404 until `crdt_lf_sync` is published.
- Not touched (other pages stay on `crdt_socket_sync`):
  `connectors/sync/both-modes.mdx` row "Custom transport" still says "the
  protocol on a transport you do not own, or one the host binds" (no client
  side); `docusaurus.config.ts` `legacyPackagePages` has no `crdt_lf_sync`
  entry (none needed: no old page). The trust page reads the new CI job by
  itself (coverage plugin, from `main.yaml`).
- `docs_bs` changes no tracked file (copies are gitignored, `npm i` left
  `package-lock.json` as is). `docs/build/` is gitignored.

### File map

Move with `git mv` (keeps history), same relative path under
`packages/core/crdt_lf_sync/`, then rewrite `package:crdt_socket_sync/src/…`
to `package:crdt_lf_sync/src/…`.

- Move: everything in `lib/src/` **except** the 7 WebSocket/`dart:io` files
  listed above and the two WebSocket clients.
- Move + rename (logic becomes the core client):
  - `lib/src/server_client/client/web_socket_client.dart` →
    `crdt_lf_sync/lib/src/server_client/client/transport_client.dart`
  - `lib/src/relay/client/web_socket_relay_client.dart` →
    `crdt_lf_sync/lib/src/relay/client/transport_relay_client.dart`
  - Then write new thin `web_socket_client.dart` / `web_socket_relay_client.dart`
    in `crdt_socket_sync` at the old paths.
- Split: `utils.dart` → `frameToBytes` goes to
  `crdt_socket_sync/lib/src/common/common/frame.dart`; the rest moves.
- Libraries of `crdt_lf_sync`: copies of today's `client.dart`,
  `server.dart`, `relay_client.dart`, `relay_server.dart`, `replica.dart`
  without `web_socket_channel_connection.dart`, plus the new clients
  (`client.dart` exports `transport_client.dart`, `relay_client.dart` exports
  `transport_relay_client.dart`).
- Libraries of `crdt_socket_sync` (same 9 URIs):
  - `client.dart`, `relay_client.dart`, `replica.dart`: `export 'package:crdt_lf_sync/<same>.dart';`
  - `server.dart`, `relay_server.dart`: export the `crdt_lf_sync` library +
    `src/common/common/web_socket_channel_connection.dart`.
  - `web_socket_*.dart`: same shape as today, on top of the above.
- Tests mirror `lib/` one to one (one test file per lib file). Rename
  `web_socket_client_test.dart` → `transport_client_test.dart` (and the
  `_timers_` and relay ones). The `frameToBytes` group of `utils_test.dart`
  → `crdt_socket_sync/test/src/common/frame_test.dart`.

### Rules to keep in mind

- Non-breaking: same 9 URIs, superset of symbols, same types, same wire
  format, same behavior (reconnect, ping, buffer).
- `crdt_lf_sync` never imports `dart:io`, `dart:html`, `package:web`,
  `web_socket_channel` or Flutter. Its tests also run with `-p chrome`.
- No new public API besides `TransportClient` and `TransportRelayClient`.
  No new `@protected` hooks. Fields are initialised in the constructor
  initializer list, not inline. No side effects added to constructors
  (existing `messages.listen(_handleMessage)` stays as it is).
- No redundant tests: move tests, do not copy them. New tests only for new
  behavior (the thin wiring).
- Docs and comments come last (step 10), with the `writing-dartdoc` and
  `writing-comments` skills. Code first, bare.
- `pubspec.lock` files are committed. After a version bump: re-run
  `fvm dart run melos bootstrap` and commit the lockfiles.
- Run tools through fvm. `melos run test` needs
  `MELOS_PACKAGES=… fvm dart run melos run test --no-select`.
- `dart test -p chrome` fails with "Connection closed" when the Mac sleeps:
  run it under `caffeinate -d -i`.

### API script (step 0)

- Folder `/tmp/issue153_api/` (outside the repo): `pubspec.yaml`
  (`analyzer: 14.7.0`, `path`), `bin/api.dart`. Output: one `== <library uri>`
  block per library, one line per name: `<name>\t<kind>\t<defining library uri>`.
- Run it with the fvm SDK (no `.fvmrc` in `/tmp`, so call the SDK binary):

  ```sh
  D=/Users/mattiapispisa/fvm/versions/3.47.5/bin/dart
  W=/Users/mattiapispisa/Documents/code/dart/my_projects/crdt/.claude/worktrees/issues-153
  cd /tmp/issue153_api
  $D run bin/api.dart $W/packages/core/crdt_socket_sync > after.txt   # all lib/*.dart
  $D run bin/api.dart $W/packages/adapters/sync/serverpod lib/sync.dart lib/relay.dart > after_serverpod.txt
  $D run bin/api.dart $W/packages/adapters/sync/dart_frog lib/sync.dart lib/relay.dart > after_dart_frog.txt
  ```

  The package must be resolved first (`melos bootstrap`).
- Baselines: `baseline.txt`, `baseline_serverpod.txt`,
  `baseline_dart_frog.txt`. In the baseline every name of `crdt_socket_sync`
  is defined under `package:crdt_socket_sync/src/…`. After the move the
  defining URI of the moved names becomes `package:crdt_lf_sync/src/…`: that
  is expected. Compare name + kind per exporting library, for example
  `diff <(cut -f1,2 baseline.txt) <(cut -f1,2 after.txt)`, and check the
  third column only for the names that stay in `crdt_socket_sync`.
- `/tmp` can be wiped on reboot: if lost, recreate the script and run it on
  the main checkout (`main` @ 4cc49233) for the baseline.

### Peer-to-peer notes (next issue, do not build now)

What 153 must keep possible, and what the P2P work will meet:

- **Transport**: a WebRTC DataChannel (reliable, ordered) keeps message
  boundaries, so it fits `TransportConnection` as is. A WebRTC
  `TransportConnector.connect()` would run the signaling + ICE negotiation;
  a reconnect calls `connect()` again, so it renegotiates for free. The
  answering peer hands its end to `host.acceptConnection(...)`.
- **Package**: a WebRTC adapter depends on `crdt_lf_sync` only. This is the
  main reason the core must stay free of `web_socket_channel`, `dart:io`
  and Flutter (`flutter_webrtc` is a Flutter plugin → separate adapter
  package, like the server adapters).
- **Shared lifecycle (step 7)** becomes the per-link driver: handshake,
  ping, outbound queue, reconnect for each peer link. Keep it private but
  shaped so a third client can use it.
- **In-memory transport pair (step 3 test helper)** is the base for P2P
  tests (N peers in one process).
- **Signaling** is pluggable (the user's framework). A default over the
  existing relay could be a plugin (message codes `100+`). Open design
  point: `PluginAwareMessageCodec` is first-wins inside the plugin range,
  deferred until a second plugin exists — a signaling plugin would be that
  second plugin.
- **Topology**: the protocol is asymmetric (handshake → response, join →
  welcome). Two peers: one runs a host, the other a `TransportClient`. But
  `CRDTServerRegistry.addDocument(documentId, {author})`
  (`lib/src/server_client/server/registry.dart:15`) creates its own
  document, so a peer that hosts its existing local document needs a
  registry that wraps it. N peers need a new design (mesh or star).
- **One client per replica**: `CRDTReplica.open(sync: CRDTSocketClient Function(CRDTDocument))`
  takes one client. Many links need an aggregate client or a replica change.
- **Plugins bind to one client** (`plugin._client = this` in
  `lib/src/common/client/client.dart`). Awareness over many links needs a
  per-link or per-mesh answer.
- A browser cannot listen on a port: a web peer can only connect, or accept
  through WebRTC.

### Risks

- **Type identity** (serverpod): an app with `crdt_socket_sync` locked at
  0.10.2 and serverpod 0.2.0 gets two different `DocumentSessionHost` types.
  Covered by the 0.10.3 patch (picked up by `^0.10.0`) and the serverpod
  CHANGELOG note.
- **Coverage** of `crdt_lf_sync` at 90 depends on the end-to-end port
  (step 3). Measure early.
- **`implementation_imports`**: if `crdt_socket_sync` needs a symbol that no
  `crdt_lf_sync` library exports, stop and ask before exporting something
  new (it would be new public API).
- Timing: the mocked `dart:io` tests and the in-memory port may behave
  differently with `fake_async`. Keep the same awaits/ticks as the original.

### Commands

```sh
# in the worktree root
fvm dart run melos bootstrap
# one package
(cd packages/core/crdt_lf_sync && fvm dart test && caffeinate -d -i fvm dart test -p chrome)
# coverage (pure Dart), see root CLAUDE.md
fvm dart test --coverage=coverage
fvm dart pub global run coverage:format_coverage --lcov --in=coverage \
  --out=coverage/lcov.info --packages=.dart_tool/package_config.json \
  --report-on=lib --check-ignore
awk -F: '/^LF:/{t+=$2} /^LH:/{h+=$2} END{printf "%.1f%%\n",100*h/t}' coverage/lcov.info
```

## Steps

### Step 0 — Setup and baselines

1. Create the worktree from `main`: `.claude/worktrees/issues-153`, branch
   `issues/153`. Move this file into the worktree root. In the worktree:
   `fvm install`, `fvm dart pub get`, `fvm dart run melos bootstrap`.
2. Baseline tests: in `crdt_socket_sync`, `fvm dart test` and
   `dart test -p chrome`. Write the counts in the progress log.
3. Baseline coverage of `crdt_socket_sync` (total and per file). Write the
   total, and the files under 90%, in the progress log.
4. API baseline: in a scratch folder **outside the repo** (for example
   `/tmp/issue153_api/`), a small Dart package with `analyzer` as a
   dependency and a script that takes a package root and prints, for each of
   the 9 libraries, its export namespace (names, sorted) and the library URI
   that defines each name. Run it on `packages/core/crdt_socket_sync` and
   save `baseline.txt`. Also save the namespaces of
   `crdt_socket_sync_serverpod` `sync.dart`/`relay.dart` and
   `crdt_socket_sync_dart_frog` `sync.dart`/`relay.dart`. If the folder is
   lost later, regenerate the baseline from the main checkout.

Done when: worktree builds, baselines are in the progress log.

### Step 1 — Package skeleton `crdt_lf_sync`

Use the `new-package` skill, part 1 only (folder). Copy from
`crdt_socket_sync`.

- `packages/core/crdt_lf_sync/pubspec.yaml`: version `0.1.0`, sdk
  `">=3.3.0 <4.0.0"`, deps `crdt_lf ^5.2.0`, `crdt_lf_persistence ^0.2.0`,
  `meta ^1.9.0` (add `hlc_dart` only if a moved file imports it; today none
  does). Dev deps: `fake_async`, `mocktail 1.0.4`, `path`, `test`,
  `persistence_conformance` (path), `ws_lint` (path). Topics:
  `[crdt, sync, transport, fugue, hlc]`.
- `analysis_options.yaml` (`include: package:ws_lint/dart.yaml`), `LICENSE`,
  `CHANGELOG.md` (one `0.1.0` entry, date `--`), README placeholder.
- `fvm dart run melos bootstrap`; `fvm dart run melos list` shows it.

Done when: the empty package resolves.

### Step 2 — Move the code

1. `git mv` the files of the "File map" into `crdt_lf_sync`. Rename the two
   clients as listed. Rewrite imports.
2. In `transport_client.dart` / `transport_relay_client.dart`: rename the
   classes to `TransportClient` / `TransportRelayClient`, drop `url`, take
   `TransportConnector connector` in the main constructor, keep the `.test`
   constructors (see "Decisions"). `TransportRelayClient` extends
   `RelaySocketClient` like today.
3. Write the 5 libraries of `crdt_lf_sync`.
4. Split `utils.dart` (`frameToBytes` stays behind).
5. `fvm dart analyze` on `crdt_lf_sync`: clean (ignore missing dartdoc
   infos until step 10 only if `public_member_api_docs` fires on the new
   constructors; note them).

Done when: `crdt_lf_sync` analyzes with no errors. `crdt_socket_sync` may be
broken until step 4.

### Step 3 — Tests of `crdt_lf_sync`

1. `git mv` the tests that follow the moved files (mirror of `lib/`), and
   the helpers they need (`fake_connection.dart`, `mock_*.dart`,
   `awareness.dart`). Leave `stub.dart` in `crdt_socket_sync`.
2. Rename the client tests (`transport_client_test.dart`,
   `transport_client_timers_test.dart`, `transport_relay_client_test.dart`,
   `transport_relay_client_timers_test.dart`) and switch them to the core
   classes.
3. Add a test helper `test/src/utils/in_memory_transport.dart`: a linked
   pair of `TransportConnection`s and a `TransportConnector` whose
   `connect()` creates a pair and hands the far end to a host's
   `acceptConnection`.
4. Port `web_socket_test.dart` and `relay/web_socket_relay_test.dart` to it:
   `DocumentSessionHost` / `RelaySessionHost` + `TransportClient` /
   `TransportRelayClient`. Same scenarios, same assertions. Name the files
   after what they test (for example `test/src/sync_test.dart`,
   `test/src/relay/relay_test.dart`) — they are integration tests, like the
   originals.
5. Portability test in `crdt_lf_sync`: walk the 5 libraries and fail on
   `dart:io` **or** `package:web_socket_channel`. Keep the guard-on-the-guard
   (a fake entry that does import it).
6. Run `fvm dart test`, `-p chrome`, coverage. Target ≥ 90%. If lower,
   find the uncovered lines and add tests only for real behavior that lost
   its coverage in the move.

Done when: all green on VM and chrome, coverage ≥ 90%.

### Step 4 — Rewire `crdt_socket_sync`

1. `pubspec.yaml`: version `0.10.3`, deps `crdt_lf_sync ^0.1.0`, `crdt_lf`,
   `meta`, `web_socket_channel`. Drop `crdt_lf_persistence` and `hlc_dart`
   if no remaining `lib/` file imports them (keep what dev tests need in
   `dev_dependencies`). Bootstrap.
2. New thin `web_socket_client.dart` / `web_socket_relay_client.dart`
   (extends, see "Decisions").
3. `frame.dart` with `frameToBytes`; fix imports of the two WebSocket
   connections. All other imports go to public `crdt_lf_sync` libraries.
4. Rewrite the 9 libraries (see "File map").
5. Tests left here: `channel_connector_test.dart`, `frame_test.dart`,
   `web_socket_server_test.dart`, `barrel_portability_test.dart` (still on
   `server.dart` / `relay_server.dart`), the timers or wiring tests that are
   about `url` / the connector only, and a short `web_socket_test.dart` +
   `relay/web_socket_relay_test.dart`: per mode, connect, one change round
   trip, reconnect (keep the existing mocked `dart:io` setup of
   `stub.dart`).
6. Run tests VM + chrome, coverage ≥ 85%.

Done when: `crdt_socket_sync` green, coverage ≥ 85%.

### Step 5 — Non-breaking check

1. Run the API script again on `crdt_socket_sync`. Every baseline name is
   still exported by the same library URI. New names allowed: only
   `TransportClient` / `TransportRelayClient` (and what they pull in, if
   anything — list it in the progress log and ask if it is more than these).
2. Run the tests of every dependent, unchanged: `crdt_socket_sync_dart_frog`
   (+ `example`, `relay_example`), `crdt_socket_sync_serverpod`
   (+ `example`, `relay_example`), `crdt_lf_recipes` (`flutter test`),
   `apps/greyhound_markdown/client`, `server_dart_frog`, `server_serverpod`,
   `crdt_socket_sync/example`, `client_example`.
3. `fvm dart run melos run recipes_check`.

Done when: no name lost, all dependents green.

### Step 6 — Adapters

1. `crdt_socket_sync_serverpod`: version `0.2.0`, depend on
   `crdt_lf_sync ^0.1.0` instead of `crdt_socket_sync`. Imports →
   `package:crdt_lf_sync/server.dart` / `relay_server.dart`. Its re-exported
   names must keep the same types (compare with the step 0 namespaces). Its
   examples keep `crdt_socket_sync`. Check the app
   `apps/greyhound_markdown/server_serverpod` (imports both).
2. `crdt_socket_sync_dart_frog`: version `0.1.1`, constraint
   `crdt_socket_sync: ^0.10.3`. `lib/sync.dart` imports `server.dart`
   instead of `web_socket_server.dart`.
3. Bootstrap, run both adapters and their examples, and the API script on
   their `sync.dart` / `relay.dart`.

Done when: both adapters green, no lost or changed re-export.

### Step 7 — Shared client lifecycle (internal)

1. In `crdt_lf_sync`, extract what `TransportClient` and
   `TransportRelayClient` share into one private component (composition, a
   private field in each client; no `@protected` hooks, no public type).
   The differences stay in the clients: opening frame (handshake vs join),
   message dispatch, reconnect delay policy, sync manager.
2. Behavior is the same: the moved client and timers tests pass unchanged.
   Coverage stays ≥ 90%.
3. Record the shape of the component in "Shared memory" (it is the base of
   the P2P link).

Done when: tests unchanged and green, no public API change (API script).

### Step 8 — Repository wiring

Follow the `new-package` skill, parts 2–7, with the decisions above:

- `.github/workflows/main.yaml`: output + filter `crdt_lf_sync`; job
  `crdt_lf_sync` (`dart_package.yaml`, `min_coverage: 90`,
  `package_name: crdt_lf_sync`, `if:` global, hlc, crdt_lf,
  crdt_lf_persistence, crdt_lf_sync); add `crdt_lf_sync` to the `if:` of
  `crdt_socket_sync`, the two adapters, the two example jobs and
  `crdt_lf_recipes`; add the job to `ci-success.needs`.
- `.github/codecov.yml` flag, `.github/dependabot.yml` directory.
- Issue templates: "Package" dropdown in the two `[sync]` templates.
- Root `README.md` "Packages" list and "Organization" tree (by hand).
- `CLAUDE.md`: root ("Packages", "Who uses whom"); new
  `packages/core/crdt_lf_sync/CLAUDE.md` (sibling shape, min coverage 90,
  gotchas: no `dart:io`/`web_socket_channel`, message code ranges, TS relay
  mirror); update `crdt_socket_sync/CLAUDE.md` (now only WebSocket) and
  `serverpod/CLAUDE.md`; the `fix-issue` skill row for `[sync]`.
- `.vscode/settings.json` cSpell words if needed.

Done when: every point of the skill is done or marked "not needed".

### Step 9 — Docs site (minimal)

`docs/docs/packages.mdx` (table + mermaid graph: `pers --> lfsync`,
`lfsync --> sync`, `lfsync --> pod`, `sync --> frog`), `introduction.mdx`,
"Imports" of `connectors/sync/index.mdx` (add the `crdt_lf_sync` libraries),
`connectors/sync/custom-transport.mdx` (new section: a client on your own
transport with `TransportClient` / `TransportRelayClient` and a
`TransportConnector`; imports from `crdt_lf_sync`; the portability guard now
covers `crdt_lf_sync`). `fvm dart run melos run docs_bs` and `docs_build`.

### Step 10 — Docs and comments pass

Load `writing-dartdoc` and `writing-comments`. Dartdoc for the new public
members (`TransportClient`, `TransportRelayClient`, their constructors) and
for the thin WebSocket clients; fix texts that still say "web socket" in
moved files when they are wrong now. CHANGELOGs (one bullet per change,
date `--`, issue link 153):

- `crdt_lf_sync` 0.1.0: first release, transport-independent core split from
  `crdt_socket_sync`; `TransportClient` / `TransportRelayClient`.
- `crdt_socket_sync` 0.10.3: built on `crdt_lf_sync`, no change for users;
  new clients re-exported.
- `crdt_socket_sync_serverpod` 0.2.0: depends on `crdt_lf_sync`, no longer
  pulls `web_socket_channel`; note about `>=0.10.3`.
- `crdt_socket_sync_dart_frog` 0.1.1: needs `crdt_socket_sync` 0.10.3.

README of `crdt_lf_sync` (no quick start), README of `crdt_socket_sync`
(one line: built on `crdt_lf_sync`).

### Step 11 — Quality gate

As in the root `CLAUDE.md`: tests (VM + chrome) of `crdt_lf_sync`,
`crdt_socket_sync`, both adapters + examples, `crdt_lf_recipes`, the app;
coverage (90 / 85 / adapters' own); `fvm dart run melos run format`, then
`analyze`; `add_license_check`; `recipes_check`; `skills_check`. Report the
output as it is.

### Step 12 — Close

Delete `PLAN_153.md`. Summarize for the user: what changed, versions,
results of step 11, open points for the P2P issue. Ask before committing.

## Progress log

| Date | Step | Result | Open points |
| --- | --- | --- | --- |
| 2026-12-04 | plan | Plan written, decisions taken with the user | — |
| 2026-12-04 | 0 | Worktree `.claude/worktrees/issues-153` on `issues/153` from `main` @ 4cc49233; plan moved in. `fvm install`, `fvm dart pub get`, `melos bootstrap`: OK, no tracked file changed. `crdt_socket_sync` tests: VM 446 passed, 0 failed, 0 skipped; chrome 372 passed, 0 failed, 0 skipped (8 files are `@TestOn('vm')`). Coverage: **90.2%** (2323/2574). Files under 90%: `transformer.dart` 0.0 (0/4), `web_socket_channel_connection.dart` 0.0 (0/9), `sync_fault.dart` 33.3 (1/3), `protocol.dart` 50.0 (2/4), `web_socket_relay_server.dart` 63.6 (7/11), `incompatibility.dart` 75.0 (6/8), `client_session.dart` 77.8 (105/135), `io_connection.dart` 77.8 (7/9), `capabilities.dart` 78.2 (61/78), `channel_connector.dart` 80.0 (4/5), `web_socket_server.dart` 83.3 (10/12), `relay/common/message.dart` 84.0 (121/144), `document_session_host.dart` 84.0 (79/94), `awareness/common/model.dart` 84.5 (49/58), `io_host.dart` 88.2 (15/17), `awareness/client/awareness.dart` 88.2 (60/68), `session_host.dart` 88.6 (147/166), `document_client_session.dart` 89.0 (113/127), `web_socket_relay_client.dart` 89.2 (181/203), `persistent_server_registry.dart` 89.5 (85/95). Files that will move (all but the 7 WebSocket/`dart:io` files), with today's tests: ~90.9% (2280/2507). API baseline in `/tmp/issue153_api/` (see "Shared memory"): `baseline.txt` (names per library: client 52, relay_client 50, relay_server 71, replica 1, server 71, web_socket_client 53, web_socket_relay_client 51, web_socket_relay_server 76, web_socket_server 76), `baseline_serverpod.txt` (sync 6, relay 7), `baseline_dart_frog.txt` (sync 7, relay 8). | Coverage of `crdt_lf_sync` will sit close to 90 (~90.9 before the e2e port): measure right after step 3. |
| 2026-12-04 | 1 | `packages/core/crdt_lf_sync/` created (new-package skill part 1 only), deps as planned, no `hlc_dart` (melos still overrides it, it is transitive). `fvm dart run melos bootstrap`: SUCCESS, 31 packages, `crdt_lf_sync` bootstrapped; no other tracked file changed (no other `pubspec.lock`). `fvm dart run melos list` shows `crdt_lf_sync`. `fvm dart analyze` in the package: "No issues found!". | Skill items left out on purpose: `lib/<name>.dart` barrel (decision: no barrel), `example/` (decision: no quick start / recipe). `CLAUDE.md` files are gitignored (see "Notes from step 1"): step 8 must decide where they go. |
| 2026-12-04 | 2 | Code moved with `git mv` (61 files, git sees renames, incl. `web_socket_client.dart` → `transport_client.dart`, `web_socket_relay_client.dart` → `transport_relay_client.dart`); imports rewritten to `package:crdt_lf_sync/…`; `TransportClient` / `TransportRelayClient` with `TransportConnector connector` + `.test`; 5 libraries written; `utils.dart` split (`frameToBytes` → `crdt_socket_sync/lib/src/common/common/frame.dart`). `fvm dart analyze` in `crdt_lf_sync`: "No issues found!" (no `public_member_api_docs` info: the old `/// Constructor` docs were kept). `dart format --output=none` on `crdt_lf_sync/lib`: 0 changed. Grep for `dart:io`, `dart:html`, `package:web/`, `web_socket_channel`, `package:flutter` in `crdt_lf_sync/lib`: no import, only 3 doc comments that mention `dart:io`. Not committed. `crdt_socket_sync` analyze: broken as expected (2018 issues). | See "Notes from step 2". `crdt_socket_sync` stays broken until step 4. |
| 2026-12-04 | 3 | 44 test files `git mv`ed to `crdt_lf_sync/test` (see "Notes from step 3"); `frameToBytes` group → `crdt_socket_sync/test/src/common/frame_test.dart`; `hlc_dart` dev dependency added. New: `test/src/utils/in_memory_transport.dart`, `test/src/sync_test.dart` (port of `web_socket_test.dart`, 17 tests), `test/src/relay/relay_test.dart` (port of `relay/web_socket_relay_test.dart`, 7 tests), `test/barrel_portability_test.dart` (5 libraries vs `dart:io` / `package:web_socket_channel`, + guard on a generated temp package that reaches both through a relative and a `package:crdt_lf_sync/` import; 6 tests). No other new test. `fvm dart test`: 431 passed, 0 failed, 0 skipped. `caffeinate -d -i fvm dart test -p chrome`: 407 passed, 0 failed, 0 skipped (2 VM-only files, 24 tests). Coverage **90.3%** (2259/2502). Files under 90%: `sync_fault.dart` 33.3 (1/3), `protocol.dart` 50.0 (2/4), `incompatibility.dart` 75.0 (6/8), `document_session_host.dart` 76.6 (72/94), `capabilities.dart` 78.2 (61/78), `client_session.dart` 78.5 (106/135), `relay/common/message.dart` 84.0 (121/144), `document_client_session.dart` 84.3 (107/127), `awareness/common/model.dart` 84.5 (49/58), `session_host.dart` 85.5 (142/166), `awareness/client/awareness.dart` 88.2 (60/68), `persistent_server_registry.dart` 89.5 (85/95). `fvm dart analyze`: "No issues found!". `fvm dart format --line-length 80 --set-exit-if-changed lib test`: 0 changed. `melos run add_license_check`: SUCCESS. `crdt_lf_sync/lib` untouched. Not committed. | (1) Left in `crdt_socket_sync/test` for step 4: `web_socket_test.dart`, `relay/web_socket_relay_test.dart` (both now also import the moved `utils/awareness.dart`: broken until step 4 shortens them), `server_client/server/web_socket_server_test.dart`, `common/client/web_socket/channel_connector_test.dart`, `common/server/barrel_portability_test.dart`, `utils/stub.dart`, new `common/frame_test.dart`. (2) Coverage margin is thin (90.3). Several `web_socket_server_test.dart` cases test `DocumentSessionHost` / `SessionHostServer` behavior (out of sync on a causally-not-ready change, snapshot + prune when aligned, broadcast survives one failing client, close sessions on stop): step 4 could move them to `crdt_lf_sync` (host tests over `FakeTransportConnection`) instead of keeping them on mocked `dart:io` — a decision for the user. |
| 2026-12-04 | 4 | `crdt_socket_sync` 0.10.3 rewired (see "Notes from step 4"): pubspec, thin `WebSocketClient extends TransportClient` / `WebSocketRelayClient extends TransportRelayClient`, 9 libraries re-export `crdt_lf_sync` (+ `WebSocketChannelConnection` in `server.dart` / `relay_server.dart`), src imports only public `crdt_lf_sync` libraries + `frame.dart`. Bootstrap: SUCCESS on the second run; changed lockfiles: `crdt_socket_sync` (+ `example`, `client_example`), `crdt_socket_sync_dart_frog` (+ `example`, `relay_example`), `crdt_socket_sync_serverpod` (+ `example`, `relay_example`), `crdt_lf_recipes`, `apps/greyhound_markdown/client`, `server_dart_frog`, `server_serverpod` (+ their `pubspec_overrides.yaml`, and `client_example/lib/generated.dart` version string). `crdt_socket_sync`: `fvm dart test` 22 passed, 0 failed; `caffeinate -d -i fvm dart test -p chrome` 5 passed, 0 failed; coverage **92.5%** (74/80), under 85%: `io_connection.dart` 77.8 (7/9), `web_socket_relay_server.dart` 81.8 (9/11), `web_socket_server.dart` 83.3 (10/12); analyze "No issues found!"; format 0 changed. `crdt_lf_sync` (2 moved host tests): VM 433 passed, chrome 409 passed, coverage **91.0%** (2277/2502), analyze clean, format 0 changed. `melos run add_license_check`: SUCCESS. API script: only `TransportClient` / `TransportRelayClient` added, nothing lost. Not committed. | Deviation: real loopback round-trip tests added (one per mode) + one "400 on a non-upgrade request" test, to reach 85% (see notes). |
| 2026-12-04 | 5 | **Non-breaking check: passed.** API script on `crdt_socket_sync` (`after_step5.txt`): `cut -f1,2` diff vs `baseline.txt` = only 4 added lines, `TransportClient` (class) in `client.dart` and `web_socket_client.dart`, `TransportRelayClient` (class) in `relay_client.dart` and `web_socket_relay_client.dart`; nothing lost, no kind changed, nothing else pulled in. Totals 501 → 505 names (489 now defined in `crdt_lf_sync`, 16 in `crdt_socket_sync`). The 16 entries (9 names) still defined in `crdt_socket_sync` (`WebSocketChannelConnection`, `WebSocketClient`, `WebSocketRelayClient`, `WebSocketServer`, `WebSocketRelayServer`, `IoWebSocketConnection`, `IoWebSocketHost`, `WebSocketServerTransformer`, `DefaultWebSocketServerTransformer`): library + name + kind + defining URI identical to the baseline. Extra: adapters' `sync.dart` / `relay.dart` identical to their baselines (name + kind, normalized URI). Dependents, unchanged, `fvm dart test` / `fvm flutter test` + `fvm dart analyze --fatal-infos .` / `fvm flutter analyze --fatal-infos .` (whole folder, incl. `routes`, `bin`, `main.dart`): `crdt_socket_sync_dart_frog` 8 passed, `example` 6, `relay_example` 2; `crdt_socket_sync_serverpod` 9, `example` 6, `relay_example` 2; `crdt_lf_recipes` 41; `greyhound_markdown/client` 114 passed + 1 skipped (e2e, needs `-DE2E=true`); `server_dart_frog` 1; `server_serverpod` 1; `crdt_socket_sync/example` 8; `client_example` 1. 0 failed everywhere; analyze "No issues found!" on all 12. `fvm dart run melos run recipes_check`: SUCCESS ("Every README and copy matches its recipes"). `git status`: clean before the plan edit (no lockfile changed). Not committed. | Chrome runs of the dependents not done (not asked by the step; the adapters' chrome suite is only `no_op_test.dart`). |
| 2026-12-04 | 6 | **Adapters done.** `crdt_socket_sync_serverpod` 0.2.0 on `crdt_lf_sync ^0.1.0`, no `crdt_socket_sync` dependency (main or dev): 6 lib files + 3 test files (import line only) → `package:crdt_lf_sync/server.dart` / `relay_server.dart`. `crdt_socket_sync_dart_frog` 0.1.1, `crdt_socket_sync: ^0.10.3`, `lib/sync.dart` imports `server.dart`. Examples and apps untouched. `fvm dart run melos bootstrap`: SUCCESS (twice: after the bumps, and after dropping the serverpod dev dependency). Changed: `serverpod/pubspec.lock` (`crdt_lf_sync` direct overridden → direct main, `crdt_socket_sync` entry removed, version), `serverpod/pubspec_overrides.yaml` (`crdt_socket_sync` override removed); version string only in the lockfiles of `serverpod/example`, `serverpod/relay_example`, `dart_frog/example`, `dart_frog/relay_example`, `apps/greyhound_markdown/server_serverpod`, `server_dart_frog`. `fvm dart test` + `fvm dart analyze --fatal-infos .`: serverpod 9 passed, `example` 6, `relay_example` 2, `server_serverpod` 1 (re-run after the follow-up); dart_frog 8, `example` 6, `relay_example` 2, `server_dart_frog` 1; 0 failed, analyze "No issues found!" on all 8. Chrome (`caffeinate -d -i`, before the follow-up): serverpod 1, dart_frog 1 passed. Format (`--line-length 80`, lib/test/bin/routes/main.dart): 0 changed in the 6 package folders. Coverage: serverpod **100.0%** (29/29, re-run after the follow-up), dart_frog **100.0%** (12/12), `min_coverage` 90 both. API script: both adapters' `sync.dart` / `relay.dart` identical to the baselines (name + kind, and normalized defining URI). Not committed. | `web_socket_channel` is still transitive in serverpod (via `relic_core`): the step 10 CHANGELOG text in the plan must change (see notes). |
| 2026-12-04 | 7 | **Shared lifecycle extracted** into the private `LinkDriver` (see "Notes from step 7"). `transport_client.dart` 666 → 331 lines, `transport_relay_client.dart` 729 → 370, new `link_driver.dart` 394 (after the follow-up). No library changed (`git diff --stat -- lib/*.dart` empty); the 4 client test files unchanged (`git diff --stat` empty). `crdt_lf_sync`: `fvm dart test` 433 passed, 0 failed; `caffeinate -d -i fvm dart test -p chrome` 409 passed, 0 failed; coverage **91.2%** (2197/2410 after the follow-up; was 91.0%, 2277/2502); `fvm dart analyze` "No issues found!"; format 0 changed. `crdt_socket_sync`: VM 22 passed, chrome 5 passed, analyze "No issues found!", format 0 changed. `melos run add_license_check`: SUCCESS. API script (`/tmp/issue153_api/after_step7.txt`): `cut -f1,2` diff vs `baseline.txt` = the same 4 added `Transport*Client` lines; file identical to `after_step5.txt`. `crdt_lf_sync` 5 libraries (`after_step7_lf_sync.txt`): no `LinkDriver` / `HandshakeGate`. Not committed. | (1) RESOLVED (follow-up, same day): the first version made the reconnect loop call `LinkDriver.connect()` directly, skipping a subclass override of `connect`. Now `LinkDriver` takes a `reconnect` callback and each client passes its `connect` tear-off. Re-checked against `git show main:` of both WebSocket clients: `connect`, `disconnect` (from `dispose`), `sendMessage` (ping, pong, handshake, `sendChange`), `requestSync` are virtual calls as at `main`. A scratch probe (subclass overriding `connect`, failing transport, `fake_async`; deleted after the run) saw more than one `connect` call for both clients. Re-run after the fix: `crdt_lf_sync` VM 433 passed, chrome 409 passed, coverage 91.2% (2197/2410), analyze clean, format 0 changed; `crdt_socket_sync` VM 22, chrome 5, analyze clean; 4 client test files unchanged; API script output identical to `after_step5.txt`. (2) `TransportClient` constructors now redirect to a private `_` (like the relay client); public parameters and types unchanged. (3) `LinkDriver` has minimal dartdoc (needed by `public_member_api_docs`); step 10 polishes it. |
| 2026-12-04 | 8 | **Repository wiring done** (new-package skill parts 2–7). Worktree (tracked): `.github/workflows/main.yaml` (output + filter, job `crdt_lf_sync` with `min_coverage: 90`, `crdt_lf_sync` in the `if:` of `crdt_socket_sync`, both adapters, both example jobs, `crdt_lf_recipes`, and in `ci-success.needs`), `.github/codecov.yml` flag, `.github/dependabot.yml` directory, "Package" dropdown (required) in `crdt_socket_sync_bug.yml` / `_en.yml`, root `README.md` (Packages list + Organization tree comment). Main checkout (local only): new `packages/core/crdt_lf_sync/CLAUDE.md`; updated root, `crdt_socket_sync`, `serverpod`, `dart_frog`, `crdt_lf_persistence`, `persistence_conformance`, `apps/greyhound_markdown` `CLAUDE.md`; `fix-issue` and `triage-enhancement` skills. YAML: the 5 edited files parse (`ruby -ryaml`); every `needs:` / `if:` name exists, outputs = filters, every job is in `ci-success.needs`. `fvm dart run melos list`: 31 packages incl. `crdt_lf_sync`. Main checkout `git status`: clean. No Dart file changed. Not committed. | See "Notes from step 8": two `if:` additions beyond the plan list (`persistence_conformance` in `crdt_lf_sync`, `crdt_lf_persistence` in `crdt_socket_sync`); stale `protocol.ts` header paths; `factory_example` name in root `CLAUDE.md`. Not needed: cSpell words (`crdt` listed, `lf` too short to be checked), `launch.json` (no example app). Step 9/10: docs pages, package READMEs, CHANGELOGs. |
| 2026-12-04 | 9 | **Docs site (minimal) done.** `packages.mdx`: `crdt_lf_sync` row in Core (docs → Custom transport, API → pub.dev), `crdt_socket_sync` row says "Built on `crdt_lf_sync`"; graph `pers --> lfsync`, `lfsync --> sync`, `lfsync --> pod`, `sync --> frog` (old `pers --> sync`, `sync --> pod` removed; matches the pubspecs). `introduction.mdx`: row "send it over a transport of your own" → `crdt_lf_sync`. `connectors/sync/index.mdx` "Imports": paragraph + the 5 `crdt_lf_sync` libraries. `custom-transport.mdx`: intro names `crdt_lf_sync`, portability paragraph covers `crdt_lf_sync` (5 libraries, no `dart:io` / `web_socket_channel`) and `crdt_socket_sync` (`server.dart` / `relay_server.dart`, no `dart:io`), new section "A client on your own transport" (`TransportClient` / `TransportRelayClient`, `TransportConnector.connect()`, short snippet). API names checked against `crdt_lf_sync/lib` and `crdt_lf` (see notes). `fvm dart run melos run docs_bs`: SUCCESS (npm: deprecation warning + 33 audit vulnerabilities, pre-existing), no tracked file changed. `fvm dart run melos run docs_build`: SUCCESS ("Generated static files in build"), no broken link or anchor warning; re-run after the last text edit: same. Not committed. | (1) pub.dev dartdoc links of `crdt_lf_sync` 404 until it is published. (2) `both-modes.mdx` "Custom transport" row does not mention the client side (page outside the step 9 list). |
| 2026-12-04 | 10 | **Docs and comments pass done** (`writing-dartdoc` + `writing-comments` loaded first). Dartdoc: `TransportClient` / `TransportRelayClient` class docs ("on any transport", one new connection per connect, link to "Custom transport"; `{@template web_socket_relay_client}` dropped, nothing else used it) and their main + `.test` constructors; thin `WebSocketClient` / `WebSocketRelayClient` (class, both constructors, `url`); `LinkDriver` polished (class, constructor inputs, `connect`, `disconnect`, `send`; restating comment `// already under connection` removed). Stale texts fixed: the 4 `crdt_lf_sync` library docs ("CRDT Socket Sync" → the mode and side), `WebSocketServer` / `WebSocketRelayServer` "of `crdt_socket_sync`" in the two host docs, serverpod `sync.dart` / `relay.dart` library docs and the `Message` comment of `test/src/sync/route_test.dart` (→ `crdt_lf_sync`). CHANGELOGs: `crdt_lf_sync` 0.1.0 (Initial Release, 2 bullets), `crdt_socket_sync` 0.10.3, serverpod 0.2.0 ("no longer on `crdt_socket_sync`", `>=0.10.3` note, no `web_socket_channel` claim), dart_frog 0.1.1; all `--`, issue 153 link. READMEs: `crdt_lf_sync` (badges, who it is for, features, links to "Custom transport" and "Sync", Roadmap/Apps/Packages block in the `update_references` order), `crdt_socket_sync` (one sentence: built on `crdt_lf_sync`, re-exports it). `both-modes.mdx` "Custom transport" row now names the client side. `fvm dart analyze`: "No issues found!" in `crdt_lf_sync`, `crdt_socket_sync`, serverpod, dart_frog. `fvm dart format --line-length 80 --set-exit-if-changed lib test`: 0 changed in the 4. `melos run recipes_check`: SUCCESS. `melos run skills_check`: SUCCESS. `git diff -U0 -- '*.dart'` filtered on lines that are not `//`/`///`: empty (no code change). Not committed. | (1) Left as is (still true): `CRDTReplica` dartdoc example uses `WebSocketClient` (a `crdt_socket_sync` class, like `CRDTSqlite` from another package); the assert/error text `(see IoWebSocketHost)` in `session_host.dart` (a string, so code; the mixin still exists in `crdt_socket_sync`); `crdt_socket_sync` library docs; serverpod README "Serve `crdt_socket_sync` sessions". (2) The "Packages" lists of the other READMEs do not name `crdt_lf_sync` yet: `update_references` adds them at release (not run). (3) `docs_build` not re-run after the `both-modes.mdx` table edit (no link added). |
| 2026-12-04 | 11 | **Quality gate: all green, nothing changed.** Logs in `/tmp/issue153_step11/`. Tests, 0 failed everywhere: `crdt_lf_sync` VM 433 passed, chrome 409 passed; `crdt_socket_sync` VM 22, chrome 5; serverpod VM 9, chrome 1, `example` 6, `relay_example` 2; dart_frog VM 8, chrome 1, `example` 6, `relay_example` 2; `crdt_socket_sync/example` 8; `client_example` (flutter) 1; `crdt_lf_recipes` (flutter) 41; `greyhound_markdown/client` (flutter) 114 passed + 1 skipped (e2e, needs `-DE2E=true`); `server_dart_frog` 1; `server_serverpod` 1. Chrome under `caffeinate -d -i`. Coverage (CI way, `coverage` 1.2.0): `crdt_lf_sync` **91.2%** (2197/2410, min 90); `crdt_socket_sync` **92.5%** (74/80, min 85); serverpod **100.0%** (29/29, min 90); dart_frog **100.0%** (12/12, min 90). Under 90 in `crdt_lf_sync`: `sync_fault.dart` 33.3, `protocol.dart` 50.0, `incompatibility.dart` 75.0, `capabilities.dart` 78.2, `client_session.dart` 78.5, `relay/common/message.dart` 84.0, `document_session_host.dart` 84.0, `awareness/common/model.dart` 84.5, `awareness/client/awareness.dart` 88.2, `session_host.dart` 88.6, `document_client_session.dart` 89.0, `persistent_server_registry.dart` 89.5, `transport_relay_client.dart` 89.6. Under 85 in `crdt_socket_sync`: `io_connection.dart` 77.8, `web_socket_relay_server.dart` 81.8, `web_socket_server.dart` 83.3. `melos run format`: SUCCESS, 31 packages, 0 changed. `melos run analyze`: SUCCESS, 31 packages, "No issues found!". Extra (root `CLAUDE.md` lists them, melos reads only `lib`/`test`): `routes`/`main.dart`/`bin` of the 4 adapter examples and the 2 app servers: format 0 changed, analyze "No issues found!". `add_license_check`, `recipes_check` ("Every README and copy matches its recipes"), `skills_check` ("Every skill passes"): SUCCESS. `git status` clean before this log line. Not committed. | None from the gate. Open points of steps 9–10 still stand (pub.dev dartdoc links 404 until `crdt_lf_sync` is published; other READMEs' "Packages" lists wait for `update_references`). |
