# CRDT

![github_starts][github_starts]
![melos_badge][melos_badge]
![repo_size][repo_size]
<div align="center">
  <img width="300" alt="logo" src="https://raw.githubusercontent.com/MattiaPispisa/crdt/refs/heads/main/assets/images/logo.png" />
</div>


- [CRDT](#crdt)
  - [Apps](#apps)
  - [Packages](#packages)
  - [Workspace structure](#workspace-structure)
    - [Melos](#melos)
    - [Setup](#setup)
    - [Organization](#organization)
    - [VS Code](#vs-code)
  - [Contributing](#contributing)
  - [Roadmap](#roadmap)


<div align="center">

[![Read the full documentation][docs_badge]][docs_link]

</div>

> **📖 The documentation of every package — use cases, connectors, deep dives,
> migrations — is on [mattiapispisa.it/crdt](https://mattiapispisa.it/crdt/docs/introduction).**
> The package READMEs are short entry points.

## Apps

- [greyhound_markdown](https://mattiapispisa.it/crdt/greyhound_markdown/) — real-time collaborative markdown editor built on `crdt_lf` ([source](./apps/greyhound_markdown/README.md))
- [ninja_greyhound](https://mattiapispisa.it/crdt/ninja_greyhound/) — the same editor, peer to peer, with rooms that have a password ([source](./apps/ninja_greyhound/README.md))

## Packages

- [hlc](./packages/core/hlc/README.md)
- [crdt_lf](./packages/core/crdt_lf/README.md)
- [crdt_lf_flutter](./packages/core/crdt_lf_flutter/README.md)
- [crdt_lf_devtools_extension](./packages/core/crdt_lf_devtools_extension/README.md)

**Sync**

- [crdt_socket_sync](./packages/adapters/sync/socket/README.md)
- [crdt_webrtc_sync](./packages/adapters/sync/webrtc/README.md)
- [crdt_socket_sync_dart_frog](./packages/adapters/sync/dart_frog/README.md)
- [crdt_socket_sync_serverpod](./packages/adapters/sync/serverpod/README.md)

**Storage**

- [crdt_lf_hive](./packages/adapters/persistence/crdt_lf_hive/README.md)
- [crdt_lf_sqlite](./packages/adapters/persistence/crdt_lf_sqlite/README.md)
- [crdt_lf_drift](./packages/adapters/persistence/crdt_lf_drift/README.md)

**Text editors**

- [crdt_lf_quill](./packages/adapters/text/crdt_lf_quill/README.md)

**Bases for adapters** (an app gets them through an adapter)

- [crdt_lf_sync](./packages/core/crdt_lf_sync/README.md)
- [crdt_lf_persistence](./packages/core/crdt_lf_persistence/README.md)

## Workspace structure
This repository is a workspace that contains multiple packages and apps.
Consistency is granted by the [melos](https://pub.dev/packages/melos) tool.

### Melos
[Melos](https://melos.invertase.dev/) ([pub.dev](https://pub.dev/packages/melos))
is a CLI tool for Dart/Flutter monorepos. It links the local packages together,
so every package can depend on the others without publishing them first, and it
runs the same command over all of them (format, analyze, test, publish, ...).

Every shared command lives in [`melos.yaml`](./melos.yaml) and runs with
`melos run <script>`:

| Script | What it does |
| --- | --- |
| `format` | formats the code (80 characters per line) |
| `analyze` | runs the analyzer with warnings and infos as errors |
| `test` / `test_flutter` / `test_chrome` | runs the Dart, Flutter and web tests |
| `benchmark` | runs the benchmarks of every package with a `benchmarks/` folder |
| `devtools_build` | builds the DevTools extension |
| `docs_bs` / `docs_build` | bootstraps and builds the documentation site (`docs/`) |
| `update_references` | propagates package/app references into the READMEs |

### Setup
The Flutter SDK is pinned with [fvm](https://fvm.app/), and the documentation
site is a [Docusaurus](https://docusaurus.io/) project, so **Node.js (with
`npm`) is required too**.

```bash
fvm install                     # installs the pinned Flutter SDK
fvm dart pub get                # resolves the workspace tools (melos included)
fvm dart run melos bootstrap    # links the packages and prepares the examples
fvm dart run melos run docs_bs  # optional: installs the documentation site (needs Node.js)
```

> **Note**
> Melos is a `dev_dependency` of the root [`pubspec.yaml`](./pubspec.yaml), so
> running it as `fvm dart run melos ...` is the safest option: you use the melos
> version pinned by this repository, with the Flutter/Dart SDK pinned by fvm.
> A globally activated melos (`dart pub global activate melos`) works as well,
> but it may be a different version than the one the workspace expects, and the
> difference usually shows up at the worst possible moment 🙃.

A command is provided to try to publish all packages:

```bash
fvm dart run melos publish --dry-run
```

This ensures that every package is formatted, analyzed, tested and built.

### Organization
The repository structure is organized as follows:

```
workspace/
├── melos.yaml # melos configuration file
├── packages/ # contains every package of the workspace
│   ├── core/ # the CRDT engine and its bindings
│   │   ├── crdt_lf/
│   │   │   ├── lib/
│   │   │   ├── example/
│   │   │   └── flutter_example/
│   │   └── .../
│   ├── adapters/
│   │   ├── persistence/ # storage backends for crdt_lf
│   │   │   ├── crdt_lf_drift/
│   │   │   ├── crdt_lf_hive/
│   │   │   └── crdt_lf_sqlite/
│   │   ├── sync/ # sync transports and server runtimes for crdt_lf_sync
│   │   │   ├── dart_frog/
│   │   │   ├── serverpod/
│   │   │   ├── socket/
│   │   │   └── webrtc/
│   │   └── text/ # rich text editor bindings
│   │       └── crdt_lf_quill/
│   └── _internal/ # private, unpublished helpers: see the packages/_internal folder
├── apps/ # contains the applications built on top of the packages
│   ├── greyhound_core/ # UI and logic of both apps
│   ├── greyhound_worker/ # code of the Cloudflare Workers of both apps
│   ├── greyhound_markdown/
│   │   ├── client/
│   │   ├── server/
│   │   ├── server_dart_frog/
│   │   └── server_serverpod/
│   └── ninja_greyhound/
│       ├── client/
│       └── server/
├── docs/ # the documentation site (Docusaurus): the full docs of every package
├── scripts/ # dart scripts used by the melos commands
└── assets/ # contains the assets used in the documentation
    └── .../
```

### VS Code
If you work with VS Code, the repository already contains a
[`.vscode`](./.vscode) folder with:

- the **recommended extensions** (Dart, Flutter, Melos, Mermaid);
- the **settings** (fvm SDK path, project dictionary for the spell checker);
- the **launch configurations** for the apps and the examples;
- the **snippets** used in the READMEs and the changelogs.

Accepting the recommended extensions gives you the smoothest experience on this
workspace.

## Contributing
Contributions are welcome: bug fixes, new features, documentation, performance
work, or anything else — a fixed typo counts too 💚.

The whole flow (roadmap, issues, pull requests, AI-assisted work) is described
in [CONTRIBUTING.md](./CONTRIBUTING.md). Please read it before opening an issue
or a pull request.

## Roadmap

<div align="center">

[![Roadmap: done, in progress, to do][roadmap_badge]][roadmap_link]

</div>

🗺️ The [project board](https://github.com/users/MattiaPispisa/projects/1) shows what is done, what is in progress and
what comes next, for every package and app. Missing something?
[Open an issue](https://github.com/MattiaPispisa/crdt/issues/new/choose): requests go on the board too.

[docs_badge]: https://img.shields.io/badge/%F0%9F%93%96%20Read%20the%20full%20documentation-mattiapispisa.it%2Fcrdt-d04848?style=for-the-badge
[docs_link]: https://mattiapispisa.it/crdt/docs/introduction
[repo_size]: https://img.shields.io/github/languages/code-size/MattiaPispisa/crdt
[github_starts]: https://img.shields.io/github/stars/MattiaPispisa/crdt?style=flat&logo=github&color=red
[melos_badge]: https://img.shields.io/badge/maintained%20with-melos-f700ff.svg?style=flat
[roadmap_badge]: https://img.shields.io/badge/%F0%9F%97%BA%EF%B8%8F%20Roadmap-done%20%C2%B7%20in%20progress%20%C2%B7%20to%20do-d04848?style=for-the-badge
[roadmap_link]: https://github.com/users/MattiaPispisa/projects/1
