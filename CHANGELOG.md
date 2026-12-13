# Changelog

All notable changes to LANning Pad are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.5.0] - 2026-12-13

### Added
- **Stop Other Server…** in the menu bar menu and the pad window, shown when sharing can't start because the port is taken. It finds the process using the port (for example a `lanpad` left running in a Terminal window you can't find), names it and its path, and asks before stopping it. Then it starts sharing. A program that isn't a LANning Pad server gets a warning, and it's never force-quit if it ignores the request.

## [0.4.1] - 2026-12-13

### Added
- Toolbar in the pad window with the sharing status, Start/Stop Sharing, Copy LAN Link, Show QR Code, and a menu for Open in Browser, the network address, Settings and Quit. On a notched MacBook with a crowded menu bar, macOS hides the app's menu bar icon behind the notch, so the app no longer depends on it.

## [0.4.0] - 2026-12-13

### Added
- Optional macOS menu bar app (`make app`, `macos/`). It starts and supervises the bundled server without Terminal and shows whether sharing is running or stopped. It opens the pad in a native window using the system WebKit, and signs in to a password-protected pad by itself.
- Menu: Show Pad, Open in Browser, Copy LAN Link, Show QR Code, choice of network address, and Start/Stop Sharing.
- Configurable global **Show Pad** shortcut (default ⌃⌥⌘L) and opt-in **Start at login**.
- Settings for port, this-Mac-only, pad file and password. The password is passed to the server through the environment, so it's never on its command line.
- App icon, built from the project image.
- `lanpad -supervised`: prints JSON `ready` and `error` events (including `port_in_use`) for the app, and exits when its stdin closes, so it can't outlive the app.

### Changed
- The startup message and `-open` use the port actually bound, so `-port 0` works.

## [0.3.0] - 2026-12-13

### Added
- Status indicator: **Saving…**, **Saved to host**, **Unsaved** (with the reason, a retry countdown, and a **Retry** button).
- Conflict handling: saves carry the revision they were based on (`If-Match`), and the host rejects them with `412` if another device changed the pad first. The page keeps your draft and offers **Keep my version** or **Load host copy**.
- **Copy text** button, with a select-and-copy fallback for plain-HTTP LAN pages where the Clipboard API isn't available.
- `-open` flag to open the pad in this machine's default browser after starting (the password is never put in the URL).
- `make test`: Go server tests and Node tests that reproduce the sync races below.
- Light and dark appearance; the text box has an accessible name.

### Changed
- Revisions are a hash of the text instead of a counter, so restarting the host with the same text doesn't cause a conflict.
- Polls send `?since=<revision>` and get `204 No Content` when nothing changed, instead of the whole pad every second.
- The page is read-only until the host's text has loaded, so early typing can't replace text you haven't seen.
- Unknown paths return 404 instead of the pad page.

### Fixed
- A failed save was never retried. Saves now retry with backoff (up to 30 s) and immediately when the host is reachable again.
- An acknowledgement for an older save could mark newer typing as saved, letting the next poll replace it.
- A read that was in flight during a save could overwrite newer text when it arrived.
- When a save's response was lost but the save had landed, the retry could report a false conflict. It's now reconciled.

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

[Unreleased]: https://github.com/chrstphr84/lanning-pad/compare/v0.5.0...HEAD
[0.5.0]: https://github.com/chrstphr84/lanning-pad/compare/v0.4.1...v0.5.0
[0.4.1]: https://github.com/chrstphr84/lanning-pad/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/chrstphr84/lanning-pad/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/chrstphr84/lanning-pad/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/chrstphr84/lanning-pad/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/chrstphr84/lanning-pad/releases/tag/v0.1.0
