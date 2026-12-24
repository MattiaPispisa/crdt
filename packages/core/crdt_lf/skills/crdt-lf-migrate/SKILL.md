---
name: crdt-lf-migrate
description: Use when you upgrade crdt_lf, hlc_dart, crdt_socket_sync, crdt_webrtc_sync or a package built on them in an app, or when code written for an older version stops compiling after an upgrade.
---

# Upgrade the crdt_lf packages of an app

The packages are released on their own, but they depend on each other: an
upgrade of one often moves others. This skill says how to find the guides
between two versions, and in what order to follow them.

## Steps

1. **Starting versions.** Read `pubspec.lock` and write down the version of
   every `crdt_lf*`, `crdt_socket_sync*`, `crdt_webrtc_sync` and `hlc_dart`
   package, transitive ones too. If the lockfile is already upgraded, read the
   old one from version control.
2. **Target versions.** Take the ones the user asked for. Otherwise take the
   latest versions that work together (`dart pub outdated` lists them). Set
   the constraints in `pubspec.yaml`, upgrade these packages with
   `dart pub upgrade` (Flutter: `flutter pub upgrade`), and read
   `pubspec.lock` again: it shows every package that moved.
3. **Peers first.** Read
   [Upgrading peers](https://mattiapispisa.it/crdt/docs/migrations#upgrading-peers).
   Some major versions change the bytes: then all peers upgrade together, and
   stored documents can be refused. If your jump includes one, tell the user
   before you change code.
4. **Guides.** Open the table of the
   [migrations](https://mattiapispisa.it/crdt/docs/migrations). For each
   package that moved, take **every** row between its starting and target
   version, not only the last one. A guide can send you to the guide of
   another package: follow it too.
5. **Changelogs.** A jump can have breaking changes and no row. For each
   package that moved, read its `CHANGELOG.md` between the two versions, and
   search for the word "Breaking": it is a heading or the start of a bullet.
6. **Apply** one version at a time, oldest first. Start with `crdt_lf`, then
   the packages built on it.
7. **Check.** Run `dart analyze` and the tests of the app (Flutter:
   `flutter analyze`, `flutter test`).
8. **Report** what you changed, and what you could not check. For example:
   documents stored by the old version, or peers that are not upgraded yet.

## Where the changelogs are

- After the upgrade, each package folder has the `CHANGELOG.md` of the target
  version, with the older releases too. Find the folder of the package in
  `.dart_tool/package_config.json`: for a pub.dev package it is in the pub
  cache, and its name ends with the version.
- Before the upgrade, or with no local copy, open the changelog page on
  pub.dev: `https://pub.dev/packages/<package>/changelog`.
