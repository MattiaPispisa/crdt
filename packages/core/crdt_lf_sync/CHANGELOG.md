## [0.2.0](https://github.com/MattiaPispisa/crdt/tree/crdt_lf_sync-v0.2.0/packages/core/crdt_lf_sync)

**Date:** --

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_lf_sync-v0.1.0...crdt_lf_sync-v0.2.0)

### Breaking

- `CRDTReplica<C extends CRDTSyncClient>` takes any client that implements the new `CRDTSyncClient`, and
  `client` is a `C?`. A `CRDTReplica` with no type argument reads only `CRDTSyncClient` members. See
  [Migrating to 0.2.0](https://mattiapispisa.it/crdt/docs/migrations/crdt_lf_sync/v0-2). [225](https://github.com/MattiaPispisa/crdt/issues/225)

### Added

- Peer-to-peer sync for transport adapters (`peer.dart`): `TransportPeerClient` keeps one `PeerLink`
  with each peer of a room, over a `PeerConnector`, with a `PeerAuthenticator` hook. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- Signaling with no transport inside: `SignalingChannel` and `TransportSignalingClient` (`signaling.dart`),
  and `SignalingHost` with rooms, `maxPeers` and `authorize` (`signaling_server.dart`). [225](https://github.com/MattiaPispisa/crdt/issues/225)

- Large messages pass in both modes: a frame over `maxFrameSize` goes as fragments. New `maxFrameSize`
  and `maxMessageSize` on the clients and hosts. See [Large messages](https://mattiapispisa.it/crdt/docs/connectors/sync/connection#large-messages). [225](https://github.com/MattiaPispisa/crdt/issues/225)
- `OutboundQueue.addAll` sends one message as several frames, and `add(urgent: true)` sends a frame
  ahead of the waiting ones. [225](https://github.com/MattiaPispisa/crdt/issues/225)

### Fixed

- A handshake that timed out no longer blocks the next `connect()`: `TransportClient` and
  `TransportRelayClient` try again instead of hanging. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- A large handshake reply on a slow link now joins: each fragment that arrives restarts the
  handshake timeout. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- A handshake reply larger than the client `maxMessageSize` now stops the client with status `error`
  and a `SyncFault` that says to raise `maxMessageSize`, instead of a download on every reconnect. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- On the web, a `TransportRelayClient` `reconnectBaseDelay` of 4096 ms or more no longer turns the
  reconnect backoff into 0 ms. [225](https://github.com/MattiaPispisa/crdt/issues/225)

## [0.1.0](https://github.com/MattiaPispisa/crdt/tree/crdt_lf_sync-v0.1.0/packages/core/crdt_lf_sync)

**Date:** --

### Initial Release

- The transport-independent sync of `crdt_lf`, split from `crdt_socket_sync`: protocol, both modes,
  plugins, session hosts and `CRDTReplica`. [153](https://github.com/MattiaPispisa/crdt/issues/153)
- `TransportClient` and `TransportRelayClient`: the two clients on a `TransportConnector` of your own.
  See [Custom transport](https://mattiapispisa.it/crdt/docs/connectors/sync/custom-transport). [153](https://github.com/MattiaPispisa/crdt/issues/153)
