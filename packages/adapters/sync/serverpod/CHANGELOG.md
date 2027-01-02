## [0.2.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync_serverpod-v0.2.0/packages/adapters/sync/serverpod)

**Date:** --

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync_serverpod-v0.1.0+1...crdt_socket_sync_serverpod-v0.2.0)

A peer on `crdt_socket_sync` 0.10.x still connects. For the order to update your peers in,
see [Migrating to 0.11.0](https://mattiapispisa.it/crdt/docs/migrations/crdt_socket_sync/v0-11).

### Breaking

- `sync.dart` exports `CentralSessionHost` in place of `DocumentSessionHost`. [153](https://github.com/MattiaPispisa/crdt/issues/153)
- `relay.dart` no longer reaches `isClientOutOfSync` and `isClientDocumentStatusCreated`, which were
  always `false` there. [153](https://github.com/MattiaPispisa/crdt/issues/153)
- A server no longer prunes on its own: set `alignedCompactAfter` on `CentralSessionHost`. See
  [History pruning](https://mattiapispisa.it/crdt/docs/migrations/crdt_socket_sync/v0-11#history-pruning). [153](https://github.com/MattiaPispisa/crdt/issues/153)

### Changed

- Depends on `crdt_lf_sync` and no longer on `crdt_socket_sync`. If you also import
  `crdt_socket_sync`, use `>=0.11.0`. [153](https://github.com/MattiaPispisa/crdt/issues/153)

## [0.1.0+1](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync_serverpod-v0.1.0+1/packages/adapters/sync/serverpod)

**Date:** 2026-11-14

- The documentation moved to the [docs site](https://mattiapispisa.it/crdt/docs/connectors/sync/server-frameworks): the README is now a short
  entry point. No functional changes since `0.1.0`. [216](https://github.com/MattiaPispisa/crdt/issues/216)

## [0.1.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync_serverpod-v0.1.0/packages/adapters/sync/serverpod)

**Date:** 2026-10-07

### Initial Release

- Serve `crdt_socket_sync` from a [Serverpod](https://pub.dev/packages/serverpod)
  web server: `CrdtSyncRoute` (`sync.dart`) and `CrdtRelayRoute` (`relay.dart`)
  upgrade the request and hand the socket to the session host.
- Refuse a connection with a normal HTTP status before the upgrade: subclass the
  route, check the request or the `Session`, then call `super.handleCall`.
- `RelicWebSocketConnection`: a `TransportConnection` over a Relic WebSocket.
