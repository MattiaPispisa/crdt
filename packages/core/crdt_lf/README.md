# CRDT LF

[![crdt_lf_badge][crdt_lf_badge]][pub_link]
[![pub points][pub_points]][pub_link]
[![pub likes][pub_likes]][pub_link]
[![codecov][codecov_badge]][codecov_link]
[![ci_badge][ci_badge]][ci_link]
[![License: MIT][license_badge]][license_link]
[![pub publisher][pub_publisher]][pub_publisher_link]

**Conflict-free Replicated Data Types for Dart and Flutter.** Build local-first,
collaborative apps: every user edits their own copy, even offline, and every
copy converges to the same state.

<div align="center">

[![Read the full documentation][docs_badge]][docs_link]

</div>

> **📖 This README is a short entry point. The complete documentation — use cases, connectors, deep dives — is on [mattiapispisa.it/crdt](https://mattiapispisa.it/crdt/docs/introduction).**

## Features

- ✍️ **Collaborative text**: the Fugue algorithm keeps concurrent typing readable
- 🅱️ **Rich text**: formats, links, headings, images and videos, merged with Peritext
- 📋 **Lists**: ordered and movable lists; concurrent moves never duplicate an item
- 🏷️ **Maps, sets, registers and counters**: observed-removed (add-wins), last-writer-wins and PN-counters
- 🌳 **Nested data**: trees of handlers, through containers and references
- 📦 **Aggregates**: domain objects built from events, with versions and migrations
- ↩️ **Undo and redo**: takes back your own edits, and leaves everyone else's alone
- 🔍 **Handler deltas**: what each change did to *your* copy, for carets and lists
- ⏱️ **Hybrid logical clock**: a causal order with no central server
- 📸 **Snapshots and a compact binary format**: prune the history, store and send bytes
- ➕ **…and more**: everything else is in the [documentation][docs_link]

## See it live

The same collaborative markdown editor, built on `crdt_lf`, in two versions.
Open one on two devices, join the same room and type together.

| <img width="96" alt="Greyhound Markdown logo" src="https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/greyhound_markdown_logo_small.png"><br>Greyhound Markdown: **relay** | <img width="96" alt="Ninja Greyhound logo" src="https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/ninja_greyhound_logo_small.png"><br>Ninja Greyhound: **peer-to-peer** |
| :---: | :---: |
| [![Open Greyhound Markdown](https://img.shields.io/badge/▶%20Open%20live%20demo-2ea44f?style=for-the-badge&logo=flutter&logoColor=white)](https://mattiapispisa.it/crdt/greyhound_markdown/) | [![Open Ninja Greyhound](https://img.shields.io/badge/▶%20Open%20live%20demo-2ea44f?style=for-the-badge&logo=flutter&logoColor=white)](https://mattiapispisa.it/crdt/ninja_greyhound/) |
| <img width="360" alt="Greyhound Markdown editor with its preview" src="https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/greyhound_editor.png"> | <img width="360" alt="Ninja Greyhound editor with its preview" src="https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/ninja_greyhound_editor.png"> |

Every handler on two simulated peers, in the browser:
[**live Flutter examples**](https://mattiapispisa.it/crdt/examples/).

<div align="center">
  <img width="500" alt="flutter_document_example" src="https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/demos/flutter_document_example.gif">
</div>

## Quick start

```sh
dart pub add crdt_lf
```

<!-- recipe:two-peers/main.dart#imports,merge -->
```dart
import 'dart:io';

import 'package:crdt_lf/crdt_lf.dart';

final alice = CRDTDocument(debugName: 'alice');
final bob = CRDTDocument(debugName: 'bob');

// The same handler id: the same text.
final aliceText = CRDTFugueTextHandler(alice, 'note');
final bobText = CRDTFugueTextHandler(bob, 'note');

aliceText.insert(0, 'Hello');
bob.importChanges(alice.exportChanges());

// A conflict: both write after "Hello", offline.
aliceText.insert(5, ' World');
bobText.insert(5, ' Dart');

// They meet again and exchange their changes.
bob.importChanges(alice.exportChanges());
alice.importChanges(bob.exportChanges());

// Each insert stays whole: never "Hello W Doarrltd".
// The peer ids pick which one comes first, so both
// print Hello World Dart, or both Hello Dart World.
stdout
  ..writeln(aliceText.value)
  ..writeln(bobText.value);
```
<!-- /recipe -->

Two documents in one program stand for two devices: in an app the changes
travel over the network ([`crdt_socket_sync`](https://pub.dev/packages/crdt_socket_sync)).
The program is a [recipe](https://mattiapispisa.it/crdt/docs/recipes/two-peers), tested in CI.

## Connect it

| You want to | Add |
| --- | --- |
| keep the document on the device | [`crdt_lf_hive`](https://pub.dev/packages/crdt_lf_hive), [`crdt_lf_sqlite`](https://pub.dev/packages/crdt_lf_sqlite), [`crdt_lf_drift`](https://pub.dev/packages/crdt_lf_drift), … ([all the adapters](https://mattiapispisa.it/crdt/docs/connectors/persistence/adapters)) |
| sync it with other peers | [`crdt_socket_sync`](https://pub.dev/packages/crdt_socket_sync), served from [Dart Frog](https://pub.dev/packages/crdt_socket_sync_dart_frog) or [Serverpod](https://pub.dev/packages/crdt_socket_sync_serverpod); peer to peer, [`crdt_webrtc_sync`](https://pub.dev/packages/crdt_webrtc_sync) |
| show it in Flutter | [`crdt_lf_flutter`](https://pub.dev/packages/crdt_lf_flutter), and [`crdt_lf_quill`](https://pub.dev/packages/crdt_lf_quill) for a rich text editor |

## Documentation

- [The document](https://mattiapispisa.it/crdt/docs/document): what it holds, and a map of its API
- [Which handler do you need?](https://mattiapispisa.it/crdt/docs/use-cases): text, rich text, lists,
  maps and sets, nested data, aggregates, undo, history, …
- [Open a replica](https://mattiapispisa.it/crdt/docs/connectors/replica): document, storage and sync in one call
- [Deep dive](https://mattiapispisa.it/crdt/docs/deep-dive): transactions, deltas, state cache, snapshots,
  binary format, …
- [Migrations](https://mattiapispisa.it/crdt/docs/migrations): one guide for each upgrade
- [Benchmarks](https://mattiapispisa.it/crdt/docs/benchmarks/crdt_lf)

## Contributing

Bug reports, ideas and pull requests are welcome: read the
[contributing guide](https://mattiapispisa.it/crdt/docs/contributing) and the
[roadmap](https://github.com/users/MattiaPispisa/projects/1).

## Roadmap

<div align="center">

[![Roadmap: done, in progress, to do][roadmap_badge]][roadmap_link]

</div>

🗺️ The [project board](https://github.com/users/MattiaPispisa/projects/1) shows what is done, what is in progress and
what comes next, for this package and the rest of the workspace. Missing something?
[Open an issue](https://github.com/MattiaPispisa/crdt/issues/new/choose): requests go on the board too.

## Apps

- [greyhound_markdown](https://github.com/MattiaPispisa/crdt/tree/main/apps/greyhound_markdown) — Real-time collaborative markdown editor built on [`crdt_lf`](https://github.com/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf), [`crdt_lf_flutter`](https://github.com/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf_flutter) and the **relay mode** of [`crdt_socket_sync`](https://github.com/MattiaPispisa/crdt/tree/main/packages/adapters/sync/socket).
- [ninja_greyhound](https://github.com/MattiaPispisa/crdt/tree/main/apps/ninja_greyhound) — Peer-to-peer collaborative markdown editor built on [`crdt_lf`](https://github.com/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf), [`crdt_lf_flutter`](https://github.com/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf_flutter) and [`crdt_webrtc_sync`](https://github.com/MattiaPispisa/crdt/tree/main/packages/adapters/sync/webrtc). No account, and no document on a server.

## Packages

Other bricks of the crdt "system" are:

- [crdt_socket_sync](https://pub.dev/packages/crdt_socket_sync)
- [crdt_lf_flutter](https://pub.dev/packages/crdt_lf_flutter)
- [crdt_lf_persistence](https://pub.dev/packages/crdt_lf_persistence)
- [crdt_lf_sync](https://pub.dev/packages/crdt_lf_sync)
- [hlc_dart](https://pub.dev/packages/hlc_dart)
- [crdt_lf_drift](https://pub.dev/packages/crdt_lf_drift)
- [crdt_lf_hive](https://pub.dev/packages/crdt_lf_hive)
- [crdt_lf_sqlite](https://pub.dev/packages/crdt_lf_sqlite)
- [crdt_socket_sync_dart_frog](https://pub.dev/packages/crdt_socket_sync_dart_frog)
- [crdt_socket_sync_serverpod](https://pub.dev/packages/crdt_socket_sync_serverpod)
- [crdt_webrtc_sync](https://pub.dev/packages/crdt_webrtc_sync)
- [crdt_lf_quill](https://pub.dev/packages/crdt_lf_quill)

[license_badge]: https://img.shields.io/badge/license-MIT-blue.svg
[license_link]: https://opensource.org/licenses/MIT
[crdt_lf_badge]: https://img.shields.io/pub/v/crdt_lf.svg
[codecov_badge]: https://img.shields.io/codecov/c/github/MattiaPispisa/crdt/main?flag=crdt_lf&logo=codecov
[codecov_link]: https://app.codecov.io/gh/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf
[ci_badge]: https://img.shields.io/github/actions/workflow/status/MattiaPispisa/crdt/main.yaml
[ci_link]: https://github.com/MattiaPispisa/crdt/actions/workflows/main.yaml
[pub_points]: https://img.shields.io/pub/points/crdt_lf
[pub_link]: https://pub.dev/packages/crdt_lf
[pub_publisher]: https://img.shields.io/pub/publisher/crdt_lf
[pub_publisher_link]: https://pub.dev/packages?q=publisher%3Amattiapispisa.it
[pub_likes]: https://img.shields.io/pub/likes/crdt_lf
[docs_badge]: https://img.shields.io/badge/%F0%9F%93%96%20Read%20the%20full%20documentation-mattiapispisa.it%2Fcrdt-d04848?style=for-the-badge
[docs_link]: https://mattiapispisa.it/crdt/docs/getting-started
[roadmap_badge]: https://img.shields.io/badge/%F0%9F%97%BA%EF%B8%8F%20Roadmap-done%20%C2%B7%20in%20progress%20%C2%B7%20to%20do-d04848?style=for-the-badge
[roadmap_link]: https://github.com/users/MattiaPispisa/projects/1
