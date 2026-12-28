## [0.1.0](https://github.com/MattiaPispisa/crdt/tree/crdt_lf_sync-v0.1.0/packages/core/crdt_lf_sync)

**Date:** --

### Initial Release

- The transport-independent sync of `crdt_lf`, split from `crdt_socket_sync`: protocol, server–client and
  relay modes, plugins and session hosts. [153](https://github.com/MattiaPispisa/crdt/issues/153)
- The server–client mode is `Central*` in code (`central_client.dart`, `central_server.dart`,
  `CentralSessionHost`); `CRDTSessionClient` and `CRDTSyncServer` are the bases of clients and servers.
- `transport.dart`, `session_host.dart` and `plugins.dart`: libraries not tied to one sync mode, for
  transport adapters and plugins.
- `TransportCentralClient` and `TransportRelayClient`: the two clients on a `TransportConnector` of your own.
  See [Custom transport](https://mattiapispisa.it/crdt/docs/connectors/sync/custom-transport). [153](https://github.com/MattiaPispisa/crdt/issues/153)
- `CRDTReplica<C extends CRDTSyncClient>`: a stored and synced document, on any client that implements
  `CRDTSyncClient`. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- Peer-to-peer sync for transport adapters (`peer.dart`): `TransportPeerClient` keeps one `PeerLink`
  with each peer of a room, over a `PeerConnector`, with a `PeerAuthenticator` hook that gets a
  `PeerAuthContext` and sends its credentials as a JSON map. `signalingRefusal` says why the room refused the peer. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- Client plugins work with a server and peer to peer, `ClientAwarenessPlugin` included: a plugin runs on a
  `PluginClient`. One that implements `PeerLinkObserver` hears the peer-to-peer links open and close. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- Signaling with no transport inside: `SignalingChannel` and `TransportSignalingClient` (`signaling.dart`),
  and `SignalingHost` with rooms, `maxPeers` and `authorize` (`signaling_server.dart`). [225](https://github.com/MattiaPispisa/crdt/issues/225)
- Large messages pass in every sync mode: a frame over `maxFrameSize` goes as binary fragments, up to
  `maxMessageSize`. See [Large messages](https://mattiapispisa.it/crdt/docs/connectors/sync/connection#large-messages). [225](https://github.com/MattiaPispisa/crdt/issues/225)
- One `faults` stream for every client error, with `SyncFault.kind`, and server `error` events with the
  `error` and `stackTrace`. See [Faults](https://mattiapispisa.it/crdt/docs/connectors/sync/connection#faults-every-error-of-a-client).
