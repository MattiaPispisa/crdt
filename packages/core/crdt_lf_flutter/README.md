# CRDT LF Flutter

[![package badge][package_badge]][pub_link]
[![pub points][pub_points_badge]][pub_link]
[![pub likes][pub_likes_badge]][pub_link]
[![codecov][codecov_badge]][codecov_link]
[![ci badge][ci_badge]][ci_link]
[![license][license_badge]][license_link]
[![pub publisher][pub_publisher_badge]][pub_publisher_link]

**Flutter reactivity for [`crdt_lf`](https://pub.dev/packages/crdt_lf).**
Rebuild your widgets when the CRDT state changes, for the whole document or for
one handler, and bind text fields and editors to collaborative text. Built on
[`provider`](https://pub.dev/packages/provider).

<div align="center">

[![Read the full documentation][docs_badge]][docs_link]

</div>

> **📖 The full Flutter guide — widgets, delta widgets, text fields, editors, presence — is on [mattiapispisa.it/crdt](https://mattiapispisa.it/crdt/docs/connectors/flutter).**

## Features

- 🌳 **`CrdtProvider`**: provides a `CRDTDocument` to the subtree
- 🔁 **`CrdtBuilder` / `CrdtSelector`**: rebuild on every document update, or on a slice
- 🎯 **`CrdtHandlerBuilder` / `Selector` / `Listener`**: rebuild only when one handler changes, nested ones included
- 🔍 **`CrdtHandlerDeltaBuilder` / `Listener`**: follow **what** each change did, for long lists and `AnimatedList`
- ✍️ **`CrdtTextFieldBuilder`**: a `TextEditingController` bound to a text handler, IME included, zero rebuilds
- 🅱️ **`CrdtRichTextFieldBuilder`**: inline formats in a `TextField`, with undo
- 🧩 **`CrdtEditorBinder`**: the sync loop for any editor (used by [`crdt_lf_quill`](https://pub.dev/packages/crdt_lf_quill))
- 👥 **`CrdtTextCursorsOverlay` / `CrdtAwarenessCursorsOverlay`**: the other peers' carets and pointers
- ➕ **…and more**: everything else is in the [documentation][docs_link]

## See it live

The same collaborative markdown editor, built with `crdt_lf` and
`crdt_lf_flutter`, in two versions. Open one on two devices, join the same room
and type together.

| <img width="96" alt="Greyhound Markdown logo" src="https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/greyhound_markdown_logo_small.png"><br>Greyhound Markdown: **relay** | <img width="96" alt="Ninja Greyhound logo" src="https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/images/ninja_greyhound_logo_small.png"><br>Ninja Greyhound: **peer-to-peer** |
| :---: | :---: |
| [![Open Greyhound Markdown](https://img.shields.io/badge/▶%20Open%20live%20demo-2ea44f?style=for-the-badge&logo=flutter&logoColor=white)](https://mattiapispisa.it/crdt/greyhound_markdown/) | [![Open Ninja Greyhound](https://img.shields.io/badge/▶%20Open%20live%20demo-2ea44f?style=for-the-badge&logo=flutter&logoColor=white)](https://mattiapispisa.it/crdt/ninja_greyhound/) |

The [example app](https://github.com/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf_flutter/example)
shows every widget on one screen, with a `⟳ rebuilt ×N` badge on each region:

<div align="center">
  <img width="500" alt="crdt_lf_flutter_example" src="https://raw.githubusercontent.com/MattiaPispisa/crdt/main/assets/demos/crdt_lf_flutter_example.gif">
</div>

## Quick start

```sh
flutter pub add crdt_lf crdt_lf_flutter
```

Provide the document to the tree:

<!-- recipe:todo-list/main.dart#provide -->
```dart
void main() {
  runApp(
    MaterialApp(
      title: 'Todos',
      home: CrdtProvider(
        // In memory: the provider creates the document and disposes it.
        create: (_) {
          final document = CRDTDocument();
          todosOf(document); // the widgets read the list under 'todos'
          return document;
        },
        child: const TodoPage(),
      ),
    ),
  );
}
```
<!-- /recipe -->

Rebuild on one handler, and read it once for an action:

<!-- recipe:todo-list/todo_page.dart#list -->
```dart
@override
Widget build(BuildContext context) {
  return Scaffold(
    appBar: AppBar(title: const Text('Todos')),
    floatingActionButton: FloatingActionButton(
      tooltip: 'New todo',
      // An action needs no rebuild: read the handler once.
      onPressed:
          () => addTodo(
            context.crdtHandler<CRDTMovableListRefHandler>('todos'),
          ),
      child: const Icon(Icons.add),
    ),
    // Rebuilds when a todo is added, removed or moved. An edit of one item
    // rebuilds only what follows it in its tile.
    body: CrdtHandlerBuilder<CRDTMovableListRefHandler>(
      id: 'todos',
      builder: (context, todos) {
        return ReorderableListView(
          // `to` is the place after the move, as `move` counts it.
          onReorderItem: todos.move,
          children: [
            // One tile per reference, so a tile index is the list index.
            for (final (index, ref) in todos.childRefs().indexed)
              switch (todos.doc.resolveHandler(ref)) {
                final CRDTMapRefHandler todo => TodoTile(
                  key: ValueKey(ref.id),
                  todo: todo,
                  onDelete: () => todos.removeChildAt(index),
                ),
                // A kind this peer does not know, from a newer peer.
                _ => ListTile(
                  key: ValueKey(ref.id),
                  title: const Text('Unknown item'),
                ),
              },
          ],
        );
      },
    ),
  );
}
```
<!-- /recipe -->

`onReorderItem` is recent in Flutter. On an older Flutter, use `onReorder`
and lower `to` by one when it is after `from`.

The whole app (`todosOf`, `addTodo`, `TodoTile`), tested in CI, is the
[todo list recipe](https://mattiapispisa.it/crdt/docs/recipes/todo-list). For a text field, see the
[note recipe](https://mattiapispisa.it/crdt/docs/recipes/flutter-note).

## Documentation

- [Flutter overview](https://mattiapispisa.it/crdt/docs/connectors/flutter): the provider and the rebuild widgets
- [Delta widgets](https://mattiapispisa.it/crdt/docs/connectors/flutter/delta-widgets)
- [Text fields](https://mattiapispisa.it/crdt/docs/connectors/flutter/text-fields): remote cursors, rich text
- [Editors](https://mattiapispisa.it/crdt/docs/connectors/flutter/editors) and [presence](https://mattiapispisa.it/crdt/docs/connectors/flutter/presence)
- [Benchmarks](https://mattiapispisa.it/crdt/docs/benchmarks/crdt_lf_flutter)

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

- [crdt_lf](https://pub.dev/packages/crdt_lf)
- [crdt_socket_sync](https://pub.dev/packages/crdt_socket_sync)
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
[package_badge]: https://img.shields.io/pub/v/crdt_lf_flutter.svg
[codecov_badge]: https://img.shields.io/codecov/c/github/MattiaPispisa/crdt/main?flag=crdt_lf_flutter&logo=codecov
[codecov_link]: https://app.codecov.io/gh/MattiaPispisa/crdt/tree/main/packages/core/crdt_lf_flutter
[ci_badge]: https://img.shields.io/github/actions/workflow/status/MattiaPispisa/crdt/main.yaml
[ci_link]: https://github.com/MattiaPispisa/crdt/actions/workflows/main.yaml
[pub_points_badge]: https://img.shields.io/pub/points/crdt_lf_flutter
[pub_link]: https://pub.dev/packages/crdt_lf_flutter
[pub_publisher_badge]: https://img.shields.io/pub/publisher/crdt_lf_flutter
[pub_publisher_link]: https://pub.dev/packages?q=publisher%3Amattiapispisa.it
[pub_likes_badge]: https://img.shields.io/pub/likes/crdt_lf_flutter
[docs_badge]: https://img.shields.io/badge/%F0%9F%93%96%20Read%20the%20full%20documentation-mattiapispisa.it%2Fcrdt-d04848?style=for-the-badge
[docs_link]: https://mattiapispisa.it/crdt/docs/connectors/flutter
[roadmap_badge]: https://img.shields.io/badge/%F0%9F%97%BA%EF%B8%8F%20Roadmap-done%20%C2%B7%20in%20progress%20%C2%B7%20to%20do-d04848?style=for-the-badge
[roadmap_link]: https://github.com/users/MattiaPispisa/projects/1
