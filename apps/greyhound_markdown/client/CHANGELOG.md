## 0.15.0

**Date:** --

### Added

- **All your rooms**: the home shows the last three, and **See all** opens the full list, with
  the rooms that are only in the local storage.
- **Delete a room** from this device, from the home or from the list, after a confirmation.
- **Any color**: the home shows the colors in a grid, with a last entry to choose your own.
- **Cursors switch**: Settings can hide the cursors of the others on this device.
- **About page**: a button on the home says what the app is.
- **Close the keyboard**: a tap on an empty spot of the home closes it.

### Changed

- **New texts**: clearer wording in every language, the welcome document in all six, and a
  person who chose no name is shown with a translated one.
- **Public relay**: it now runs `RelaySessionHost` of `crdt_lf_sync`.
  [269](https://github.com/MattiaPispisa/crdt/issues/269)

## 0.14.0

**Date:** 2026-11-03

### Added

- **Version history**: a button in the room opens the note as it was after each change. Move
  through the changes to see who made each one and when. The history is read-only.
  [112](https://github.com/MattiaPispisa/crdt/issues/112)

## 0.13.0

**Date:** 2026-10-07

### Added

- **Markdown preview** option in Settings: turn it off to leave an empty room
  blank, without the sample document in the editor and the preview.

### Changed

- Navigation moves to declarative `go_router` routes. The changelog page is
  now `/settings/changelog`; the old `/changelog` link still opens it.
- Add `get_it` as the service locator; it provides the router and the loggers.
- Info logs with `en_logger`, one prefixed logger per area (`[ROOM]`,
  `[SYNC]`, `[ROUTER]`, …): rooms, connection, peers, settings, exports.

## 0.12.0

**Date:** 2026-09-27

### Changed

- Update `crdt_socket_sync` to `0.10.0`: a room opens through `CRDTReplica`.
- A room opened without a connection now joins the relay by itself once it is reachable 
  (related to `crdt_socket_sync: 0.10.0`).

## 0.11.0

**Date:** 2026-09-19

### Changed

- Update `crdt_lf` to `5.0.0`
- Update `crdt_socket_sync` to `0.9.0` 

## 0.10.0

**Date:** 2026-09-07

### Added

- **Undo and redo**, from the toolbar or with ⌘Z / ⌘⇧Z (Ctrl on Windows and
  Linux). An undo takes back what *you* wrote and leaves what everyone else
  wrote in place. A burst of typing is one undo, not one per character.
- **A room now survives a reload without a connection.** Each room is kept in
  the browser's storage as it changes, so reloading offline — or on a relay
  that has forgotten the room — brings your text back instead of an empty
  page. What you wrote offline reaches everyone else as soon as you are back
  online.
- **The last rooms you opened are listed on the home page.** The room id is
  the only name a document has, so this is the way back into one you did not
  write down. It works offline: the room is already on your device.
- **Added localization.** English, Spanish, French, German, Italian and
  Portuguese. It follows your device language on the first visit, and Settings
  has a Language picker to force one or go back to following the device.

## 0.9.0

**Date:** 2026-08-29

### Changed

- Thanks to the new versions of `crdt_lf` (v`4.1.0`) and `crdt_lf_flutter` (v.`0.5.0`), which introduce “run” and “delta,” the editor is faster and uses less memory

## 0.8.0

**Date:** 2026-08-22

### Changed

- Update `crdt_lf` to `4.0.0`
- Update `crdt_lf_flutter` to `0.4.0`
- Update `crdt_socket_sync` to `0.7.0` 

## 0.7.0

**Date:** 2026-08-02

### Added

- Export the document as Markdown, HTML or PDF, from the room toolbar. The
  PDF embeds its fonts, so accented text survives; images come out as their
  alt text and emoji are not drawn.
- **Line numbers** — a numbered gutter beside the source.
- **Word wrap** — turn it off and long lines run as far as they need to, with the editor scrolling sideways and following the caret.

### Changed

- Update `crdt_lf` to `3.5.0` 

## 0.6.0

**Date:** 2026-08-02

### Changed

- Update `crdt_lf` to `3.4.3` 

## 0.5.0

**Date:** 2026-07-30

### Added

- Appearance (light/dark/system)
- User settings are preserved (username, color, appearance)
- Improved Home accessibility
- Keyboard shortcut for the most used formatting actions — bold, italic, inline
  code and link.
- Splash screen during app bootstrap.
- The credit line links to the author's site.

### Changed

- Update `crdt_lf_flutter` to `0.3.0` 

## 0.4.0

**Date:** 2026-07-26

### Added

- View the app changelog from the About page.

## 0.3.0

**Date:** 2026-07-26

### Changed

- Sync now runs on the `crdt_socket_sync` relay

## 0.2.0

**Date:** 2026-07-21

[101](https://github.com/MattiaPispisa/crdt/issues/101)

### Added

- Keyboard shortcuts for the markdown editor.
- Placeholder text in the editor.
- Settings, including a licenses page.
- Syntax highlighting

## 0.1.0

Initial release: real-time collaborative markdown editor built on `crdt_lf`.
