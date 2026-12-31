## [0.1.0](https://github.com/MattiaPispisa/crdt/tree/crdt_lf_sync-v0.1.0/packages/core/crdt_lf_sync)

**Date:** --

### Initial Release

- The base of the sync adapters of `crdt_lf`, split from `crdt_socket_sync`. An app uses a ready
  package, such as `crdt_socket_sync` or `crdt_webrtc_sync`. [153](https://github.com/MattiaPispisa/crdt/issues/153)
- Central and relay modes: protocol, clients, servers, plugins and session hosts. Central mode is
  `Central*` in code (`central_client.dart`, `central_server.dart`, `CentralSessionHost`). [153](https://github.com/MattiaPispisa/crdt/issues/153)
- For adapter and plugin authors: `transport.dart`, `session_host.dart` and `plugins.dart`, with
  `TransportCentralClient` and `TransportRelayClient` on your own `TransportConnector`. [153](https://github.com/MattiaPispisa/crdt/issues/153)
- Peer-to-peer mode: `TransportPeerClient` with authentication (`peer.dart`), and signaling with rooms,
  `maxPeers` and `authorize` (`signaling.dart`, `signaling_server.dart`). [225](https://github.com/MattiaPispisa/crdt/issues/225)
- `CRDTReplica`, a stored and synced document on any `CRDTSyncClient`, and client plugins with a
  server and peer to peer. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- [Large messages](https://mattiapispisa.it/crdt/docs/connectors/sync/connection#large-messages) in every mode, one
  [`faults`](https://mattiapispisa.it/crdt/docs/connectors/sync/connection#faults-every-error-of-a-client) stream per client, and server `error` events with their cause. [225](https://github.com/MattiaPispisa/crdt/issues/225)
