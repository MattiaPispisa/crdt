---
name: crdt-lf-app-setup
description: Use when you add crdt_lf to an app or change how a document lives in it - keeping it on the device, syncing it with other peers through a relay or a server, opening and closing it in a Flutter page, showing it in widgets, or sharing presence such as cursors.
---

# Set up crdt_lf in an app

A `CRDTDocument` lives in memory: storage, sync and Flutter are packages
around it.

## Before you write code

- Read the versions in `pubspec.lock`, and the dartdoc of the installed
  packages: their folders are in `.dart_tool/package_config.json`.
- The API changes between major versions, so read it there. To upgrade old
  code, use the `crdt-lf-migrate` skill.

## Decide

1. **Which packages.** `crdt_lf_persistence` and `crdt_lf_sync` come with
   the adapters below.
   - Storage: `crdt_lf_hive`, `crdt_lf_sqlite` or
     `crdt_lf_drift`.
     [Which adapter](https://mattiapispisa.it/crdt/docs/connectors/persistence#which-adapter)
   - Sync through a server: `crdt_socket_sync`, plus the adapter of your server
     framework.
     [Server frameworks](https://mattiapispisa.it/crdt/docs/connectors/sync/server-frameworks)
   - Sync peer to peer: `crdt_webrtc_sync`.
     [Peer-to-peer](https://mattiapispisa.it/crdt/docs/connectors/sync/peer-to-peer)
   - Flutter: `crdt_lf_flutter`. Rich text editor: `crdt_lf_quill`.
2. **Which sync mode.**
   [Three modes](https://mattiapispisa.it/crdt/docs/connectors/sync#three-modes)
   - Central: the backend reads the data.
   - Relay: simple server, rooms on demand.
   - Peer-to-peer: data stays on the devices; peers sync while both are
     online.
3. **Which recipe.** Copy the closest one:
   - [offline-first-replica](https://mattiapispisa.it/crdt/docs/recipes/offline-first-replica):
     Flutter, storage and relay.
   - [flutter-note](https://mattiapispisa.it/crdt/docs/recipes/flutter-note):
     Flutter, storage only.
   - [notes-list](https://mattiapispisa.it/crdt/docs/recipes/notes-list):
     many documents in one app.
   - [shared-outline](https://mattiapispisa.it/crdt/docs/recipes/shared-outline):
     nested data, saved and synced.
   - [presence-cursors](https://mattiapispisa.it/crdt/docs/recipes/presence-cursors):
     presence and remote carets.
   - [peer-to-peer-text](https://mattiapispisa.it/crdt/docs/recipes/peer-to-peer-text):
     Flutter, no storage.
   - [server-client-sync](https://mattiapispisa.it/crdt/docs/recipes/server-client-sync),
     [relay-rooms](https://mattiapispisa.it/crdt/docs/recipes/relay-rooms):
     a `dart:io` server and its clients.
   - None fits: [all the recipes](https://mattiapispisa.it/crdt/docs/recipes).

## Rules

1. Open the document with `CRDTReplica.open`. By hand: restore, then connect.
   [Open a replica](https://mattiapispisa.it/crdt/docs/connectors/replica)
2. Keep one peer id per device: build the document with the replica or
   `openDocument`, not `CRDTDocument()`.
   [Peer identity](https://mattiapispisa.it/crdt/docs/connectors/persistence/how-it-works#peer-identity)
3. Use the same `documentId` and handler ids on every peer.
   [The document](https://mattiapispisa.it/crdt/docs/document)
4. Build handlers on `replica.document` after `open`. Register nested kinds in
   `onDocument`.
   [Open a replica](https://mattiapispisa.it/crdt/docs/connectors/replica)
5. Dispose your undo managers and listeners, then `await replica.close()`.
   Never dispose a document that a replica
   or a backend owns.
   [Open a replica](https://mattiapispisa.it/crdt/docs/connectors/replica)
6. Pass `onStorageError` (replica) or `onError` (persistence).
   [When a write fails](https://mattiapispisa.it/crdt/docs/connectors/persistence/how-it-works#when-a-write-fails)
7. Set up the storage adapter before `open`.
   [Adapters](https://mattiapispisa.it/crdt/docs/connectors/persistence/adapters)
8. Flutter: `CrdtProvider.value` on the replica's document, then
   `CrdtHandlerBuilder` or `CrdtTextFieldBuilder`, not `StreamBuilder` and
   `setState`.
   [Flutter](https://mattiapispisa.it/crdt/docs/connectors/flutter)
9. Read `connectionStatusValue` first: the stream replays nothing. On
   `ConnectionStatus.unsupported`, ask for an app update.
   [Connection status](https://mattiapispisa.it/crdt/docs/connectors/sync/connection#connection-status)
10. Send presence (online users, carets) through `ClientAwarenessPlugin`, not
    the document.
    [Awareness](https://mattiapispisa.it/crdt/docs/connectors/sync/plugins#awareness-plugin)
11. If the app saves or syncs, prune through its connector, not `takeSnapshot`.
    Never prune peer to peer.
    [Snapshots](https://mattiapispisa.it/crdt/docs/document/snapshots-history)
12. Central server: `addDocument` each document before a client asks for it.
    [Central mode](https://mattiapispisa.it/crdt/docs/connectors/sync/central)

## Example

Open a note from the device, synced through a relay:

<!-- recipe:offline-first-replica/open_note.dart#open -->
```dart
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:crdt_socket_sync/replica.dart';
import 'package:crdt_socket_sync/web_socket_relay_client.dart';
import 'package:flutter/foundation.dart';

/// Opens the note on this device, and syncs it through the relay at [url].
///
/// Completes once the local copy is ready, even when the relay is down.
Future<CRDTReplica> openNote(String url) async {
  final replica = await CRDTReplica.open(
    // The relay room: every peer of the note opens the same id.
    documentId: 'note',
    storage: CRDTHive.open,
    sync:
        (document) => WebSocketRelayClient(
          url: url,
          document: document,
          author: document.peerId,
        ),
    // Without it, a storage that cannot be read makes `open` throw. With it,
    // the note starts empty and in memory.
    onStorageError: (error, stack) => debugPrint('Storage error: $error'),
  );
  CRDTFugueTextHandler(replica.document, 'note');
  return replica;
}
```
<!-- /recipe -->

Open it in a page, and close it with the page:

<!-- recipe:offline-first-replica/note_page.dart#lifecycle -->
```dart
late final Future<CRDTReplica> _replica = openNote(widget.url);

@override
void dispose() {
  // Stops the sync, writes what is still waiting, closes the storage.
  unawaited(_replica.then((replica) => replica.close()));
  super.dispose();
}
```
<!-- /recipe -->
