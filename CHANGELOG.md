# Changelog

All notable changes to LANning Pad are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.2.0] - 2026-12-11

### Added
- `-password` flag (or `LANPAD_PASSWORD` environment variable) that puts the pad behind a browser password prompt (HTTP Basic Auth; any username).
- Startup message says whether a password is set.
- `VERSION` file, embedded into the binary so `lanpad -version` is correct with or without `make`.
- This changelog.

## [0.1.0] - 2026-12-10

### Added
- Go rewrite of the original Python prototype: one shared textarea synced across browsers on the local network.
- Single self-contained binary with the page embedded; `make` targets for macOS (universal), Linux and Windows.
- Text saved to `~/.lanpad.txt` (write-then-rename, mode 0600); `-port`, `-bind`, `-file` and `-version` flags.

[Unreleased]: https://github.com/chrstphr84/lanning-pad/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/chrstphr84/lanning-pad/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/chrstphr84/lanning-pad/releases/tag/v0.1.0
