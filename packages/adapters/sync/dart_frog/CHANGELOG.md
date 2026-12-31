## [0.2.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync_dart_frog-v0.2.0/packages/adapters/sync/dart_frog)

**Date:** --

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/crdt_socket_sync_dart_frog-v0.1.0+2...crdt_socket_sync_dart_frog-v0.2.0)

A peer on `crdt_socket_sync` 0.10.x still connects. For the order to update your peers in,
see [Migrating to 0.11.0](https://mattiapispisa.it/crdt/docs/migrations/crdt_socket_sync/v0-11).

### Breaking

- `relay.dart` no longer reaches `isClientOutOfSync` and `isClientDocumentStatusCreated`, which were
  always `false` there. [153](https://github.com/MattiaPispisa/crdt/issues/153)
- A server no longer prunes on its own: set `alignedCompactAfter` on `CentralSessionHost`. See
  [History pruning](https://mattiapispisa.it/crdt/docs/migrations/crdt_socket_sync/v0-11#history-pruning). [153](https://github.com/MattiaPispisa/crdt/issues/153)

### Changed

- Needs `crdt_socket_sync` 0.11.0. [153](https://github.com/MattiaPispisa/crdt/issues/153)

### Deprecated

- `DocumentSessionHost`: use `CentralSessionHost`. [153](https://github.com/MattiaPispisa/crdt/issues/153)

## [0.1.0+2](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync_dart_frog-v0.1.0+2/packages/adapters/sync/dart_frog)

**Date:** 2026-11-14

- The documentation moved to the [docs site](https://mattiapispisa.it/crdt/docs/connectors/sync/server-frameworks): the README is now a short
  entry point. No functional changes since `0.1.0+1`. [216](https://github.com/MattiaPispisa/crdt/issues/216)

## [0.1.0+1](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync_dart_frog-v0.1.0+1/packages/adapters/sync/dart_frog)

**Date:** 2026-10-07

- Documentation release: refreshes the README published on pub.dev. No functional changes since `0.1.0`.

## [0.1.0](https://github.com/MattiaPispisa/crdt/tree/crdt_socket_sync_dart_frog-v0.1.0/packages/adapters/sync/dart_frog)

**Date:** 2026-10-04

### Initial Release

Serve `crdt_socket_sync` from a [Dart Frog](https://pub.dev/packages/dart_frog)
backend, one library per mode. `sync.dart`: `crdtSyncWebSocketHandler` upgrades
a route's request and hands the socket to a `DocumentSessionHost`,
`crdtSyncHostProvider` puts the host where `context.read` will find it.
`relay.dart`: the same two for a `RelaySessionHost`.

Because the upgrade happens inside a route, the request — headers, cookies,
whatever middleware put in the context — is available before the socket exists,
so a connection can be authenticated and turned away with an ordinary
`Response` rather than refused after the handshake.
