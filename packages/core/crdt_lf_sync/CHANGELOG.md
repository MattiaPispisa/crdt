## [0.1.0](https://github.com/MattiaPispisa/crdt/tree/crdt_lf_sync-v0.1.0/packages/core/crdt_lf_sync)

**Date:** --

### Initial Release

- The transport-independent sync of `crdt_lf`, split from `crdt_socket_sync`: protocol, both modes,
  plugins, session hosts and `CRDTReplica`. [153](https://github.com/MattiaPispisa/crdt/issues/153)
- `TransportClient` and `TransportRelayClient`: the two clients on a `TransportConnector` of your own.
  See [Custom transport](https://mattiapispisa.it/crdt/docs/connectors/sync/custom-transport). [153](https://github.com/MattiaPispisa/crdt/issues/153)
