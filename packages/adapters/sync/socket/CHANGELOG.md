## [0.11.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.11.0/packages/adapters/sync/socket)

**Date:** --

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.10.3...crdt_socket_sync-v0.11.0)

### Breaking

- `CRDTReplica` is generic over its client: a `CRDTReplica` with no type argument reads only
  `CRDTSyncClient` members. Write `CRDTReplica<WebSocketClient>` (or `<WebSocketRelayClient>`) to read
  the others. See [Migrating to 0.11.0](https://mattiapispisa.it/crdt/docs/migrations/crdt_socket_sync/v0-11). [225](https://github.com/MattiaPispisa/crdt/issues/225)
- `ClientSyncPlugin.client` is a `PluginClient`: a plugin that uses other members checks the type of
  the client. See the same guide. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- Server–client values moved out of the shared types, to `CentralMessageType`, `CentralServerEventType`
  and `CentralProtocol`, in `client.dart` and `server.dart`. The relay libraries do not export them.
  See [What breaks](https://mattiapispisa.it/crdt/docs/migrations/crdt_socket_sync/v0-11#what-breaks).
- `ServerEvent.type` is a `ServerEventTypeValue`: a `switch` expression on it needs a wildcard case.
  `isClientOutOfSync` and `isClientDocumentStatusCreated` need `server.dart`.
- `capabilities` and `statedCapabilities` moved from the base client to `TransportCentralClient`:
  `WebSocketRelayClient` loses them, and it never used them.
- `client.faults` also reports connection errors, refusals and plugin errors. Filter on
  `SyncFaultKind.data` for the old behavior. See [Errors](https://mattiapispisa.it/crdt/docs/migrations/crdt_socket_sync/v0-11#errors).
- `applyChange` of a server registry throws on a failed change: `false` means only a duplicate, which
  no longer gives an `error` event.
- `PluginAwareMessageCodec.decode` throws when a codec fails: the codec of a plugin returns `null` for
  a `type` that is not its own.
- A server no longer prunes on its own: aligned snapshots need `alignedCompactAfter`. See
  [History pruning](https://mattiapispisa.it/crdt/docs/migrations/crdt_socket_sync/v0-11#history-pruning).

### Added

- `alignedCompactAfter` on `WebSocketServer` and `CentralSessionHost`: aligned snapshots once the log
  holds more changes than this.

- Large messages pass in both modes: `WebSocketClient`, `WebSocketRelayClient`, `WebSocketServer` and
  `WebSocketRelayServer` take `maxFrameSize` and `maxMessageSize` (a larger opening reply stops the
  client with a `SyncFault`). See [Large messages](https://mattiapispisa.it/crdt/docs/connectors/sync/connection#large-messages). [225](https://github.com/MattiaPispisa/crdt/issues/225)
- `SyncFault.kind`: what sort of failure a fault is. See
  [Faults](https://mattiapispisa.it/crdt/docs/connectors/sync/connection#faults-every-error-of-a-client).
- `ServerEvent` and `SessionEventGeneric` carry the `error` and `stackTrace` of an exception.
- `TransportClosedException`: a client fault for a lost connection gives the WebSocket close code and
  reason.

### Deprecated

- The old names (`CRDTSocketClient`, `CRDTSocketServer`, `SyncManager`, `DocumentSessionHost`, …) are
  aliases of the new ones. See [New names](https://mattiapispisa.it/crdt/docs/migrations/crdt_socket_sync/v0-11#new-names).

### Fixed

- A handshake that timed out no longer blocks the next `connect()`: `WebSocketClient` and
  `WebSocketRelayClient` try again instead of hanging. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- On the web, a `WebSocketRelayClient` `reconnectBaseDelay` of 4096 ms or more no longer turns the
  reconnect backoff into 0 ms. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- Server errors no longer end up as uncaught errors in the zone: they are `error` events.
- Two server `error` events no longer print the content of a message or of a frame.
- `connectionStatus` also emits the final `disconnected` when a connected client is disposed.
- A successful `connect()` and a `disconnect()` give back every reconnect attempt, so a later lost
  connection is retried again.
- A served state that cannot be imported leaves the status on `error`: a ping or a send no longer
  turns it into `connected`.
- A lost connection stops the pings of the client.
- A connection lost again while a reconnect waits no longer stays `connected`.
- The last connection is closed when the reconnect attempts run out.
- `connect()` after `dispose()` returns `false` and opens nothing.
- A client whose document has a newer snapshot than the server's merges the state: it no longer drops
  the changes of others in silence.
- A client whose snapshot holds changes the server or relay lacks reports a `data` fault and stops
  sending, so they are no longer lost in silence. A relay client also remembers the ones
  that a later snapshot hides.
- A change that a snapshot already covers is no longer applied twice, on the server or on the client.
- A relay client asks for the room state when a change depends on one it lacks, and no longer uploads
  a snapshot that covers it. This also holds after a relay starts again empty.
- A change saved twice in a relay room no longer stops the next client from joining.
- A change the server saves reaches the other clients, also when its sender disconnects at once.
- A relay that cannot save a push or read a room closes the connection 10 seconds later, so the client
  sends its changes again.
- A relay client no longer gets a partial room when a snapshot is saved while the relay reads it.
- A change that reaches a relay client while it joins no longer hides older changes of the same author.
- A relay client no longer stops on a snapshot it cannot merge when it already holds all the changes in it.
  When it does stop, the changes that come after the snapshot wait: they no longer hide the ones in it.
  Each one asks for the room state again, so the client goes on as soon as it can.
- A relay server no longer answers a corrupt ping, pong or error as a message of the wrong protocol.
- A connection lost while it opens is a failed connect: `connect()` returns `false` and it is retried.
- `disconnect()` cancels the pending handshake, so the next `connect()` opens a new connection.
- Overlapping `connect()` calls share one connection and one result: a second connection no longer
  opens and stays open after `disconnect()`.
- A `disconnect()` or `dispose()` at the moment a connection opens closes it: it no longer stays open, nor
  ends in an uncaught error.
- A send that ends after its connection is lost no longer sets the status back to `connected`.
- A send on a lost connection fails: it no longer opens a second connection with no handshake.
- A relay server ignores a snapshot older than the stored one, or past its last `seq`: log entries are
  no longer lost.
- Overlapping `start()` and `stop()` calls on a server open one server, and `stop()` closes it.
- A server that stops or is disposed no longer keeps or loses a session, nor fails on a late event.
- The end of a session no longer removes a new session with the same id.
- `PersistentServerRegistry` closes a document even when its storage fails to close.
- `CRDTReplica.close` closes the backend even when the storage fails to close.
- `CRDTReplica.open` rethrows the error of `sync` also when the clean-up fails.
- `PersistentServerRegistry` opens a document again after its release failed.
- `PersistentServerRegistry.releaseDocument` keeps a document open when its last write fails: the
  write was lost. `onError` reports it, and the next release tries again.
- `PersistentServerRegistry.removeDocument`: an edit that arrives during the removal no longer brings the
  document back. `addDocument` waits for the removal and starts an empty one.
- A client that joins while `PersistentServerRegistry` writes a snapshot gets that snapshot: it no longer
  misses the changes the snapshot pruned.
- A `WebSocketServer` whose registry fails on a change or on a status request closes the session 10
  seconds later, so the client sends again: the change was lost, or asked for again without a pause.
- `InMemoryCRDTServerRegistry.addDocument` keeps a document it already has.
- `InMemoryCRDTServerRegistry` serves the snapshot a document got by import: a client saw an empty document.
- With `alignedCompactAfter`, the aligned snapshot is taken again when only some authors wrote, and
  once when two pings align together.
- A server handles the changes of a client in order: a slow storage no longer drops one as out of sync.
- A client whose change is refused as out of sync checks again what the server lacks, before it sends
  more: a pruned edit is no longer lost in silence.
- A request for a document that is removed meanwhile gets a "document not found" reply.
- A session that ends while it joins is no longer registered with the plugins.
- A slow client no longer holds up the broadcasts to the others, or the close of their sessions.
- A `messageBroadcasted` event lists only the clients that got the message.
- A server `dispose()` closes everything also when `onStop` throws, and runs once.
- `isConnected` of a connection is `false` after its `close()`.
- The server example exits when it cannot start.
- `ServerAwarenessPlugin` ignores a query or an update for a document the session has not joined, and
  an update that names another client. No presence stays behind a session that ended.
- After an automatic reconnect, `ClientAwarenessPlugin` no longer shows the client a second time, under
  the id of its old session.
- `ClientAwareness` and `DocumentAwareness` compare by content, with a matching `hashCode`.

## [0.10.3](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.10.3/packages/core/crdt_socket_sync)

**Date:** --

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.10.2+1...crdt_socket_sync-v0.10.3)

### Changed

- Built on the new `crdt_lf_sync`, which now holds the protocol: no change for users, every library
  keeps its API. It also exports `TransportCentralClient` and `TransportRelayClient`. [153](https://github.com/MattiaPispisa/crdt/issues/153)

## [0.10.2+1](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.10.2+1/packages/core/crdt_socket_sync)

**Date:** 2026-11-14

- The documentation moved to the [docs site](https://mattiapispisa.it/crdt/docs/connectors/sync): the README is now a short
  entry point. No functional changes since `0.10.2`. [216](https://github.com/MattiaPispisa/crdt/issues/216)

## [0.10.2](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.10.2/packages/core/crdt_socket_sync)

**Date:** 2026-10-23

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.10.1...crdt_socket_sync-v0.10.2)

### Fixed

- Capabilities passed to the client also name `CRDTDocument.builtInCapabilities`, so a server
  holding deleted handlers does not refuse a client that states its build in full. Needs
  `crdt_lf` 5.2.0. [143](https://github.com/MattiaPispisa/crdt/issues/143)

## [0.10.1](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.10.1/packages/core/crdt_socket_sync)

**Date:** 2026-10-10

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.10.0...crdt_socket_sync-v0.10.1)

### Fixed

- `dispose` handles its async work better: the futures it does not wait for
  (closing streams, cancelling subscriptions) are now in `unawaited`, like the
  calls that run in the background (reconnect, sync requests, awareness
  messages). No change in behavior.

## [0.10.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.10.0/packages/core/crdt_socket_sync)

**Date:** 2026-10-04

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.9.0...crdt_socket_sync-v0.10.0)

### Breaking

- `CRDTServerRegistry` has a new getter, `snapshots`. A registry that `implements` it without
  `CRDTServerRegistryDocuments` must add it; return `const Stream.empty()` to keep the old behavior.

### Added

- **The server half of both protocols can run on a transport it does not own** (an HTTP
  framework, an isolate port, a test pipe): `DocumentSessionHost` and `RelaySessionHost` take
  connections through `acceptConnection`. `WebSocketServer` and `WebSocketRelayServer` are now
  their `dart:io` subclasses, with the same API. See
  [Hosting on your own transport](https://mattiapispisa.it/crdt/docs/connectors/sync/custom-transport).
- **`CRDTReplica`** opens and closes a client document with its local storage and its sync
  client, in the order that keeps the data. [144](https://github.com/MattiaPispisa/crdt/issues/144)
- `keepSnapshots` on `PersistentServerRegistry`: how many snapshots each document keeps on disk.

### Changed

- A running `DocumentSessionHost` sends each snapshot a document takes to its clients, once the
  registry has stored it; `PersistentServerRegistry` waits for `whenStored` on the snapshot
  version. `snapshots` moved to `CRDTServerRegistry`, filled by `DocumentSnapshotFeed`.
- Needs Dart 3.3 and `crdt_lf_persistence` 0.2.0 or later.

### Fixed

- A relay welcome whose snapshot is concurrent with the client's becomes a `SyncFault`, instead of
  a silent divergence between peers.
- `InMemoryCRDTServerRegistry` builds each document under its own id, and `getLatestSnapshot`
  returns a snapshot a document took by itself.
- A client whose first `connect()` fails now retries; `disconnect()` and `dispose()` stop it, and
  also stop a `connect()` still in progress.
- A relay server disposes its plugins before closing its event stream.

## [0.9.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.9.0/packages/core/crdt_socket_sync)

**Date:** 2026-09-19

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.8.0...crdt_socket_sync-v0.9.0)

### Breaking

Needs `crdt_lf: ^5.0.0`. A 0.8.0 peer still connects: both new handshake fields are optional on
read. See [Migrating from 0.8.x to 0.9.0](https://mattiapispisa.it/crdt/docs/migrations/crdt_socket_sync/v0-9).

- `Protocol.version` (the string `'1.0.0'`) is replaced by `Protocol.protocolVersion`, an `int`.
- `ConnectionStatus` has a new value, `unsupported`, so an exhaustive `switch` needs another case.
- A `CRDTSocketClient` subclass no longer provides `connectionStatus`,
  `connectionStatusValue` or a status controller of its own: the base class owns
  them, and a transport only calls `updateConnectionStatus`.
- `PluginAwareMessageCodec` takes the protocol's codec and the plugins' codecs
  apart (`PluginAwareMessageCodec(defaultCodec: ..., pluginCodecs: ...)`)
  instead of one flat list. `fromPlugins` is unchanged.

### Added

- **An incompatible client is refused at the handshake instead of failing later.** Both peers state
  the protocol version they speak, and the client states what its build can read
  (`DocumentCapabilities`). The server compares that with what the document's data asks for
  (`DocumentRequirements`), answers `UNSUPPORTED_PROTOCOL_VERSION` or `UNSUPPORTED_CLIENT`, and
  closes. Snapshot blob layouts are compared as a range per handler type, so a build that reads an
  older layout is not refused; `SnapshotBlobTooNew` and `SnapshotBlobTooOld` say which way it failed.
  The client latches the refusal in the terminal `ConnectionStatus.unsupported` and exposes it on
  `CRDTSocketClient.incompatibility`. A relay checks the version only.
  [142](https://github.com/MattiaPispisa/crdt/issues/142)

### Changed

- **What the client cannot apply is reported on the new `CRDTSocketClient.faults`, not thrown.**
  Applying runs inside the socket's read callback, where a throw became an uncaught zone error.
  Only a causal gap still triggers `requestDocumentStatus()`; re-serving the document cannot fix
  anything else. `faults` replays nothing, so `CRDTSocketClient.lastFault` holds the last one for
  a listener that subscribed late.

- **A frame the server cannot read is answered with `INVALID_MESSAGE`.** One that threw on the way
  in used to be logged and nothing more, leaving the client waiting for a reply that never came.

### Fixed

- **A plugin's codec now writes the plugin's messages.** It only took part in decoding before: the
  protocol's codec answered for every message, so a plugin whose codec is not the default JSON —
  binary, an envelope, encrypted — put the wrong bytes on the wire and the peer refused them. A
  message from `MessageTypeValue.firstPluginValue` up now goes to the plugins' codecs, anything
  below to the protocol's.

- **A codec that throws no longer hides the ones after it.** Handed a frame it was not written for,
  a codec can throw instead of declining, and that ended the search — so adding a plugin could stop
  an existing one's messages from being read.

- **A transport says when the peer closes it.** A clean close left no trace: the next frame opened a
  second socket behind the client's back, one that never handshakes, so the client looked connected
  and every change it sent was dropped by the server in silence. The close is now reported on
  `Transport.incoming`, which is what drives the reconnect, and sending on a closed transport throws.

- **A session closes its socket however it ends.** Only `close()` did, so a client dropped for a
  heartbeat timeout — or for a transport error, or a failed send — left its socket and its incoming
  subscription alive for the life of the process.

- **A client no longer throws in debug on a frame it was not meant to read.** A frame from a plugin
  it does not have, or bytes with no readable type, are dropped the way the server drops them.

## [0.8.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.8.0/packages/core/crdt_socket_sync)

**Date:** 2026-09-07

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.7.0...crdt_socket_sync-v0.8.0)

### Added

- **`PersistentServerRegistry`**: a `CRDTServerRegistry` that keeps every document it serves on disk.
  It takes any `CRDTStorageBackend` — `CRDTHive`, `CRDTDrift` or `CRDTSqlite` — and gives each
  document a `CRDTDocumentPersistence`, so writes are batched, a snapshot replaces the one before it,
  and a prune drops exactly what it covered. Documents open lazily, `compactAfter` snapshots one once
  its log gets long, and the `snapshots` stream is how a server learns to broadcast the new status.

- **`PersistentServerRegistry.releaseDocument`**, and the `idleAfter` that calls it on a timer: the
  other half of the lazy open. It writes what the document holds, closes it, and leaves the id in the
  catalog — the room is still served, and the next `getDocument` reads it back. Without it a server
  holds every room it has ever served.

- **`ServerDocumentCatalog`**, with `BackendDocumentCatalog` and `InMemoryServerDocumentCatalog`: what
  answers `documentIds`, `hasDocument` and `documentCount`. The default asks the backend, so the
  server keeps no second list and finds its documents again after a restart — which also makes
  `removeDocument` a delete rather than a forget; use `releaseDocument` for that.
  `InMemoryServerDocumentCatalog` is for a server that should start empty every time.

### Fixed

- **A relay client now catches the relay up after a restart.** A change written while offline came
  back from storage as an imported change, never as a local one, so nothing pushed it and it stayed
  on that device for good. The welcome's version vector is now reconciled against the document, as
  the server-client mode already did at handshake — so an offline-first client only has to open its
  persistence before `connect()`. It also heals a room the relay lost.

- **A server shutdown writes what its clients had already sent.** `WebSocketServer.dispose` disposed
  each document by hand, which on a durable registry read every document back into memory, never
  flushed the pending writes, and left the registry holding disposed documents. `CRDTServerRegistry`
  now has a `close()`, no-op by default, and `dispose` calls that instead.

- **`RelaySyncManager.dispose` stops the pushes.** A `flush` already in flight could still write to a
  client that was closing.

### Changed

- `RelayPendingQueue` holds `Change`s and encodes them at push time, so a client writing while
  offline no longer pays for a push that is not happening. It also skips a change already waiting.

- Requires `crdt_lf: ^4.2.0`, and now depends on `crdt_lf_persistence` — the storage contract only, so
  the sync is still tied to no backend.

## [0.7.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.7.0/packages/core/crdt_socket_sync)

**Date:** 2026-08-16

- Requires `crdt_lf: ^4.0.0` instead of `>=3.0.0 <5.0.0`. 
- The Dart floor moves to `>=3.0.0`, which `crdt_lf` now needs.

## [0.6.1](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.6.1/packages/crdt_socket_sync)

**Date:** 2026-07-28

Widens the `crdt_lf` constraint to `>=3.0.0 <5.0.0`. No functional changes, and no migration of existing databases.

## [0.6.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.6.0/packages/crdt_socket_sync)

**Date:** 2026-07-26

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.5.0+2...crdt_socket_sync-v0.6.0)

**Breaking changes (Dart names only — not the protocol)**

The CRDT-aware sync frames and session-event values now live under `Sync*`
types. These are pure **source-level renames**: update the identifiers, **the
on-the-wire messages stay byte-identical** (a `0.5.x` and a `0.6.0` peer still talk to
each other).

Messages:

- ~~`Message.change`~~ → **`SyncMessage.change`**
- ~~`Message.changes`~~ → **`SyncMessage.changes`**
- ~~`Message.documentStatus`~~ → **`SyncMessage.documentStatus`**
- ~~`Message.documentStatusRequest`~~ → **`SyncMessage.documentStatusRequest`**
- `Message.fromJson` now decodes only the shared frames (ping/pong/error); in a
  custom codec chain it: `SyncMessage.fromJson(json) ?? Message.fromJson(json)`.

Session events:

- ~~`SessionEventType.handshakeCompleted`~~ → **`SyncSessionEventType.handshakeCompleted`**
- ~~`SessionEventType.documentStatusCreated`~~ → **`SyncSessionEventType.documentStatusCreated`**
- ~~`SessionEventType.changeApplied`~~ → **`SyncSessionEventType.changeApplied`**
- ~~`SessionEventType.clientOutOfSync`~~ → **`SyncSessionEventType.clientOutOfSync`**

### Added

- **Relay mode** — a second sync model where the server stays *dumb*: it only
  stores change blobs opaquely and rebroadcasts them per room, never parsing
  CRDT data, so all merging happens on the clients. This enables a
  CRDT-agnostic backend (no `crdt_lf` on the server, easy to port to other
  runtimes, including serverless). Adds the `relay_client`,
  `web_socket_relay_client`, `relay_server` and `web_socket_relay_server`
  libraries; see the README for the full picture. [100](https://github.com/MattiaPispisa/crdt/issues/100)

### Fixed

- The client libraries now actually export `ClientSyncPlugin` and
  `SocketClientProvider` (the plugin barrel previously self-exported, forcing
  `src/` imports for custom client plugins).

## [0.5.0+2](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.5.0+2/packages/crdt_socket_sync)

**Date:** 2026-07-19

- Documentation release: refreshes the CHANGELOG and docs published on pub.dev. No functional changes since `0.5.0`.

## [0.5.0+1](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.5.0+1/packages/crdt_socket_sync)

**Date:** 2026-07-18

- Documentation release: refreshes the CHANGELOG and docs published on pub.dev. No functional changes since `0.5.0`.

## [0.5.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.5.0/packages/crdt_socket_sync)
**Date:** 2026-07-08

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.4.0...crdt_socket_sync-v0.5.0)

This release is a general pass to improve the sync process and clean up the
code following the improvements introduced in `crdt_lf` v3.0.0
(see [#87](https://github.com/MattiaPispisa/crdt/issues/87)).

### Added

- Client-side dead-connection detection: the client tracks pong replies and, if
  no pong arrives within `Protocol.pingTimeout`, treats the connection as dead
  and reconnects. Ping/pong durations are injectable via the `WebSocketClient`
  constructors.
- Backpressure: outbound sends are serialized through a bounded per-connection
  queue. A peer that exceeds `Protocol.maxBufferSize` of un-flushed data is
  disconnected (and re-syncs on reconnect) instead of growing memory without
  bound. The bound is injectable on both `WebSocketClient` and `WebSocketServer`.
- Server auto-snapshot: clients report their version vector on pings, and the
  server takes a snapshot and prunes confirmed history once every connected
  client has confirmed a common frontier (`ServerEventType.snapshotCreated`).
- `PingMessage` gained an optional `versionVector` field. This is
  backward-compatible on the wire (older peers ignore the extra field).

### Fixed

- `WebSocketServer.stop()` now actually closes every client session (previously a
  method tear-off meant sessions were never gracefully closed).
- A broadcast no longer aborts when a single client's send fails: the failing
  client is dropped and the message still reaches every other subscribed client.
- Incoming client frames are decoded per-frame instead of through a shared
  buffer, so a single malformed/undecodable frame can no longer poison the
  decoding of every subsequent message.
- Text frames are decoded with UTF-8 on both client and server (previously the
  client used `codeUnits`, corrupting multi-byte payloads).
- `InMemoryCRDTServerRegistry`: The server's out-of-sync recovery path is no longer dead code:
  `InMemoryCRDTServerRegistry.applyChange` now propagates
  `CausallyNotReadyException` so the server tells the client to re-sync instead
  of silently dropping the change.
- The awareness client no longer clobbers its own just-updated presence when a
  full state message arrives from the server.
- The awareness throttler now fires the trailing action in a burst (the last
  cursor position is no longer dropped).

## [0.4.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.4.0/packages/crdt_socket_sync)
**Date:** 2026-06-11

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.3.0...crdt_socket_sync-v0.4.0)

**Breaking changes**

Wire protocol changed: `Change`, `Snapshot`, and `VersionVector` payloads are now transmitted as base64-encoded binary strings instead of JSON objects. Servers and clients running different versions are not compatible.

Affected message fields:
- `HandshakeRequestMessage.versionVector` — was `Map<String, dynamic>`, now a base64 string.
- `HandshakeResponseMessage.versionVector`, `.snapshot`, `.changes[*]` — same change.
- `ChangeMessage.change` — was `Map<String, dynamic>`, now a base64 string.
- `ChangesMessage.changes[*]` — was `List<Map>`, now `List<String>` (base64).
- `DocumentStatusMessage.versionVector`, `.snapshot`, `.changes[*]` — same change.
- `DocumentStatusRequestMessage.versionVector` — same change.

Updated `crdt_lf` dependency to `^3.0.0`.

### Changed

- All binary payloads in messages now use the compact binary format from `crdt_lf` 3.0.0 (`Change.toBytes`, `VersionVector.toBytes`, `Snapshot.toBytes`), reducing message size and eliminating JSON parsing overhead on the hot path.
- chore: improved documentation adding design diagrams
- chore: update tests

## [0.3.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.3.0/packages/crdt_socket_sync)
**Date:** 

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.2.0...crdt_socket_sync-v0.3.0)

**Breaking changes**
- `CRDTServerRegistry.addDocument` takes a `documentId` and `author` parameter
- `CRDTServerRegistry` methods now return a `Future`
- rename client `requestSnapshot` to `requestSync`

### Added
- Feature: add `messageCodec` parameter to `WebSocketServer` and `WebSocketClient`
- Feature: `JsonMessageCodec` now supports `toEncodable` and `reviver` parameters
- Feature: added out of sync error handling
- Feature: added `messageBroadcasted` and `messageSent` server events
- Feature: added `ChangesMessage`

### Changes
- Document status request can be sent without a version vector
- chore: added code coverage references

### Fixed 
- Fixed sync problems during client disconnection
- Fixed transporter subscription on connection error
- Fixed double call on "onNewSession"

## [0.2.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.2.0/packages/crdt_socket_sync)
**Date:** 2025-06-26

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.1.0...crdt_socket_sync-v0.2.0)

**Breaking changes**
- `encode` and `decode` methods of `MessageCodec` have nullable return type

### Added
- Feature: add plugin system
- Feature: add awareness plugin

### Fixed
- Fixed: Fix a missing status update during first connection
- Fixed: Fix a bug where the `connect` start a reconnection loop if the connection is lost

## [0.1.0+1](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.1.0+1/packages/crdt_socket_sync)
**Date:** 2025-06-14

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync-v0.1.0...crdt_socket_sync-v0.1.0+1)


### Fixed
- Chore: update readme links

## [0.1.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync-v0.1.0/packages/crdt_socket_sync)
**Date:** 2025-06-14

**Initial release**
