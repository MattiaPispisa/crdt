## [1.2.0+2](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v1.2.0+2/packages/core/hlc)

**Date:** 2027-01-02

- Documentation release: refreshes the CHANGELOG and docs published on pub.dev. No functional changes since `1.2.0`.

## [1.2.0+1](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v1.2.0+1/packages/core/hlc)

**Date:** 2026-11-14

- The documentation moved to the [docs site](https://mattiapispisa.it/crdt/docs/deep-dive/time-hlc): the README is now a short
  entry point. No functional changes since `1.2.0`. [216](https://github.com/MattiaPispisa/crdt/issues/216)

## [1.2.0](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v1.2.0/packages/core/hlc)

**Date:** 2026-10-07

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/hlc_dart-v1.1.0+3...hlc_dart-v1.2.0)

### Added

- `HybridLogicalClock.max` and `HybridLogicalClock.min`.
- Benchmarks for encoding, decoding, comparing, `localEvent` and `receiveEvent`.

### Changed

- The constructor throws a `RangeError` unless `l` fits in 48 bits and `c` in 16 bits, both
  non-negative (it asserted only the sign before); `parse` throws a `FormatException`.

### Fixed

- A counter past 65535 wrapped in `toUint8List` and `toInt64`: `localEvent` and `receiveEvent`
  now move `l` forward by 1 and restart `c` from 0. The 8-byte format is unchanged.

## [1.1.0+3](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v1.1.0+3/packages/core/hlc)

**Date:** 2026-10-04

- Documentation release: refreshes the CHANGELOG and docs published on pub.dev. No functional changes since `1.1.0`.

## [1.1.0+2](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v1.1.0+2/packages/hlc)

**Date:** 2026-07-19

- Documentation release: refreshes the CHANGELOG and docs published on pub.dev. No functional changes since `1.1.0`.

## [1.1.0+1](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v1.1.0+1/packages/hlc)

**Date:** 2026-07-18

- Documentation release: refreshes the CHANGELOG and docs published on pub.dev. No functional changes since `1.1.0`.

## [1.1.0](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v1.1.0/packages/hlc)
**Date:** 2026-06-11

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/hlc_dart-v1.0.0...hlc_dart-v1.1.0)


### Added

- Added encoder/decoder for 8-byte buffer for desktop and web interoperability

## [1.0.0](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v1.0.0/packages/hlc)
**Date:** 2025-08-18

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/hlc_dart-v0.3.1...hlc_dart-v1.0.0)


### Added

- Can set a `maxDrift` for `receiveEvent` (added `ClockDriftException`)
- `asDateTime` to get the logical/physical part of the timestamp as a `DateTime` object
- `nextTimestamp` and `merge` to update the clock without mutating the original instance

### Changed
- chore: setup .github/workflows and update coverage links [33](https://github.com/MattiaPispisa/crdt/issues/33)
- chore: improve documentation on `toInt64`
- Assert non-negative logical time and counter

## [0.3.1](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v0.3.1/packages/hlc)
**Date:** 2025-06-26

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/hlc_dart-v0.3.0...hlc_dart-v0.3.1)


### Changed

- Update documentation

## [0.3.0](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v0.3.0/packages/hlc)
**Date:** 2025-05-10

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/hlc_dart-v0.2.0...hlc_dart-v0.3.0)


### Changed

- chore: apply linter rules
- chore: more documentation on public api

## [0.2.0](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v0.2.0/packages/hlc)
**Date:** 2025-04-27

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/hlc_dart-v0.1.3...hlc_dart-v0.2.0)


### Added

- `happenedAfter`
- `operator >=`
- `operator <=`
- `operator >`
- `operator <`

## [0.1.3](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v0.1.3/packages/hlc)
**Date:** 2025-04-21

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/hlc_dart-v0.1.2...hlc_dart-v0.1.3)


### Changed

- Updated `CHANGELOG.md`

## [0.1.2](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v0.1.2/packages/hlc)
**Date:** 2025-04-04

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/hlc_dart-v0.1.1...hlc_dart-v0.1.2)


### Changed

- Shorter `pubspec.yaml` description

## [0.1.1](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v0.1.1/packages/hlc)
**Date:** 2025-04-02

[compare to previous release](https://github.com/MattiaPispisa/crdt/compare/hlc_dart-v0.1.0...hlc_dart-v0.1.1)


### Added

- Tests, 100% coverage

### Changed

- Improved static analysis
- chore: update README

### Fixed

- chore: fix repository link

## [0.1.0](https://github.com/MattiaPispisa/crdt/tree/hlc_dart-v0.1.0/packages/hlc)
**Date:** 2025-04-01

**Initial release**


Initial release

### Added
- Local event handling
- Message exchange between peers
- Causality detection
- Serialization to/from 64-bit integers
- Thread-safe implementation
- Zero dependencies
