# Changelog

All notable changes to LANning Pad are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.22.0] - 2026-12-23

### Added
- **Optional auto-refresh for open pads.** With `-auto-refresh 30m`, or **Settings › Sharing › Auto-Refresh › Reload open pads every**, open pad pages reload themselves that often, so pages left open on other devices pick up a newer page after an update. A page reloads only when nothing can be lost: its text is saved, no upload is listed, nobody has typed for 10 seconds, and the host answers. The cursor, selection and scroll position stay put. Off by default; at least one minute.

## [0.21.0] - 2026-12-22

### Security
- **Updates are checked before they're installed.** The app installs a new version only if it's signed by the same certificate as the running copy and hasn't been changed since. `lanpad -update` installs only if the release's `SHA256SUMS` carries a valid signature from the release key built into `lanpad`, and the download matches it. A release without those files is refused. The check starts with the update after this one, since the version doing the updating is the one that checks.
- The install script stops when a release has no `SHA256SUMS`, instead of installing unchecked.

### Fixed
- **About LANning Pad** in the menu bar menu now shows the About window. Opened while another app was in front, it closed or hid before it could be seen. It now stays until you close it.
- The update prompt no longer opens with the version you have; it names the new version and what's new in it.

## [0.20.0] - 2026-12-22

### Added
- **Optional timeout for stalled uploads.** With `-upload-timeout 1m`, or **Settings › Sharing › Uploads › Drop an upload that stalls for**, an upload that sends nothing for that long is dropped, its partial file is deleted, and the room it held is freed. Before, a sender that stopped sending but kept the connection open held that room until sharing stopped. Only silence counts: a slow upload that keeps sending is never dropped. Off by default.

## [0.19.0] - 2026-12-18

### Added
- **Optional limit on password guesses.** With `-max-password-tries N`, or **Settings › Sharing › Access › Lock out a device after**, a device that enters N different wrong passwords is refused, even with the right password, until it's unlocked on the host. The app asks right away whether to let it try again and lists locked devices under **Locked Out** in the menu. `lanpad` prints a line and takes `unlock`, `unlock <address>`, `unlock all` and `locked` typed in its window. Off by default.
  - Repeating the same wrong password counts once, so open tabs still using an old password don't lock their device. A correct password resets the count, this computer is never locked out, and stopping sharing unlocks everyone.

## [0.18.0] - 2026-12-18

### Security
- **Websites can no longer read the pad.** A page could point a name it controls at this computer (DNS rebinding) and read the pad as if it were its own. The server now answers only to IP addresses, `localhost` and the computer's own name, and returns 421 for any other name.
- **Websites can no longer change the pad.** A page could post to the pad's address in the background and replace its text or add files, even with a password set. Saves, uploads and removals are now accepted only from the pad's own page, using the `Sec-Fetch-Site` and `Origin` headers browsers add. Pages that were already open and `curl` scripts keep working unchanged.
- Shared file names lose invisible formatting characters, such as the right-to-left override that can make `exe.txt` look like `txt.exe`.

### Added
- **`-allow-host`**, and **Settings › Sharing › Other Names for This Mac** in the app, for opening the pad by another name, such as a Tailscale name. `*.ts.net` allows a whole domain.

### Changed
- `lanpad --help` notes that a `-password` value is visible in `ps`, and suggests `LANPAD_PASSWORD`.

### Removed
- `lanpad.py`, the original Python version, which nothing used.

## [0.17.0] - 2026-12-15

### Added
- **Links in the pad**: `http://`, `https://` and `www.` addresses are underlined. ⌘-click opens one (Ctrl-click on Windows and Linux); a plain click still edits the text. The pad itself is still a plain text box, so typing, syncing and undo work as before.
- In the Mac app, links open in the browser chosen in Settings, and right-clicking a link adds **Open Link** and **Copy Link**.

### Changed
- The README explains macOS Terminal's "Possible Malware, Paste Blocked" prompt on a first paste, with a screenshot.

## [0.16.0] - 2026-12-14

### Added
- **Install script**: `curl -fsSL https://raw.githubusercontent.com/chrstphr84/LANning-Pad/main/install.sh | sh` installs the app and `lanpad` on a Mac, or `lanpad` on Linux, and checks each download against the release's new `SHA256SUMS`.

### Changed
- The repository is now `chrstphr84/LANning-Pad`; links in the app, `lanpad` and the docs point there. Old links still work.
- The app always checks for updates once a day; the setting and the "last checked" line are gone from Settings.
- The alert-sound note under the shortcut moved behind an ⓘ button, with **Stop the Sound…** inside, so it no longer squeezes into a narrow column.
- More room between the Settings title bar and its tabs. The README starts with how to install.

## [0.15.0] - 2026-12-14

### Added
- **Open in Browser** button in the pad window's toolbar.
- **Settings › General › Open in Browser uses**: the system default browser, or any browser installed on this Mac.

### Changed
- Settings is wider, with margins on both sides, and section notes are left-aligned. **Stop the Sound…** gets its own line instead of being squeezed beside the note.

## [0.14.0] - 2026-12-14

### Added
- **Remove All** and **Select** in the Shared files list: clear every file, or tick several and remove them together, with one confirmation instead of two clicks per file. The server accepts `DELETE /files?all=1` or `DELETE /files?id=…&id=…`.

## [0.13.0] - 2026-12-14

### Changed
- Appearance: **Blur** is a slider (Off to 100%) instead of on/off, so what's behind a see-through pad can be softened a little or frosted heavily. A pad that had blur on starts at 50%.

## [0.12.1] - 2026-12-14

### Added
- Hold the pointer over the menu bar icon to see the sharing status, any error, and how many devices are connected.
- **Stop the Sound…** under the shortcut field: with Accessibility allowed, LANning Pad keeps the shortcut's own key presses from other apps, so the app in front no longer plays its alert sound at each tap. Other keys are untouched.

### Changed
- The update prompt lists up to three highlights and sums up the rest, instead of the full release notes. **Release Notes** still opens them on GitHub.
- Double- and triple-taps follow the system double-click speed (between 0.35 and 0.6 seconds) instead of a fixed 0.35 seconds.

## [0.12.0] - 2026-12-14

### Added
- History: once the pad has gone 5 seconds without a change, its text is added to `~/.lanpad-history.txt` with the time, so overwritten text can be found again. It keeps the last 1,000 lines by default. Set it in Settings › Sharing › History, or with `lanpad -history-lines N` (`0` = off) and `-history <file>`. Text pending when `lanpad` stops (Ctrl+C, or the app quitting) is still recorded.
- A new menu bar icon with status states: cables unplugged when not sharing, plugged in while sharing, arrows when the pad changes, and a red ✕ when sharing couldn't start. Settings › Appearance shows them all.
- **Settings… (⌘,)**, **About LANning Pad** and **Check for Updates…** in the app menu, shown when the Dock icon is on. ⌘, also opens Settings from the pad window.
- `docs/SIGNING-SETUP.md`: step-by-step setup of the local signing identity, with troubleshooting.

### Changed
- Appearance: **Transparency** (0–90%) replaces Opacity, so the pad can be made see-through. Blur is now off by default. An earlier opacity setting carries over.
- The three menu bar icon styles are replaced by the one icon with status states.
- `make-signing-cert.sh` also sets the key's partition list, so `codesign` can use the key without a keychain prompt that keeps coming back.
- `build-app.sh` falls back to ad-hoc signing, with a warning, when the local signing identity can't be used, instead of failing the build.

## [0.11.0] - 2026-12-13

### Added
- **Check for Updates…** in the menu, the pad window's ⋯ menu and Settings › General. It finds the latest GitHub release, shows its notes, and installs it over this copy, then relaunches. It also checks automatically once a day; a setting turns that off.
- Opened from outside Applications, the app offers to move itself there. If an older copy is in Applications, it quits that copy and replaces it.
- `lanpad -update` replaces the binary with the latest release, and `lanpad -check-update` only reports. Downloads are accepted only from GitHub's hosts.
- `make install-app` quits the running app, replaces the copy in Applications, and reopens it. Before, it deleted the app while it was running.
- `make release-assets` and `make publish-release` build and publish a GitHub release with the zipped app and every `lanpad` binary.
- `macos/make-signing-cert.sh` creates a local signing identity. Builds signed with it keep Input Monitoring and other permissions across updates.

## [0.10.0] - 2026-12-13

### Added
- Settings › Appearance for the pad window on this Mac: System, Light or Dark; background and text colors from the macOS color picker; opacity with optional blur; high contrast; Restore Defaults. Changes apply as you make them. With only a background color, text switches between dark and light to stay readable.
- A new menu bar icon: a one-color version of the app icon's computer, with the screen lit while sharing and dark while stopped. It flashes when a new device connects; that can be turned off. You can also pick a computer with network cables (unplugged while stopped) or the earlier antenna.

## [0.9.0] - 2026-12-13

### Added
- Connected devices. `lanpad` prints a line when a device connects: its IP address, device type and browser, and its hostname (reverse DNS) and MAC address (ARP) when available. `-quiet` turns this off.
- In the Mac app, the toolbar shows how many devices are connected, with details in a popover, and the menu lists them with Copy commands. There's a setting to turn this off. Devices that fail the password aren't listed. The list is never served over the network.
- Stop sharing automatically: `-idle-timeout` (no edits, uploads, downloads or browsing for that long) and `-max-duration` (that long after starting). An open, unused pad doesn't count as activity. Both are in the app's Settings › Sharing, and the app says why sharing stopped.
- Mac app: **Keep the pad window on top of other apps**, which also shows it on every Space.
- Mac app: **Show LANning Pad in the Dock**.
- Mac app: an **About** window (closes when you click elsewhere).
- Mac app: a **Help** tab in Settings.
- `lanpad --help` describes usage, with examples, ahead of the options.
- `MANUAL.md`: a manual for the app and the command-line tool.
- The pad and Browse pages have a favicon, plus an icon for phone home screens.
- An opt-in shortcut trace for diagnosing keyboards (`debugShortcuts`, see the manual).

### Fixed
- Tap and hold shortcuts timed key presses with the event's own timestamp, which isn't reliably in nanoseconds. They now use the app's clock.
- Recording a shortcut, then switching to another app, left recording on and the shortcut paused.

## [0.8.1] - 2026-12-13

### Changed
- The shortcut editor is a fixed-size field, like the shortcut fields in other Mac apps. It shows **Record Shortcut** when empty. While recording, it has an accent border, shows the modifiers as you hold them, and has ↺ (revert) and ⓧ (clear) inside it. Clicking elsewhere also reverts.
- Nothing moves while you edit: the trigger menu, the left/right checkbox and the permission line always keep their places.
- Left/right modifiers show as a small L or R under each symbol in Settings, and as L⌃ or R⌥ in the menu, so long combinations still fit.
- The permission line always says where things stand: no permission needed, Input Monitoring allowed, or needed, with **Allow…** and then **Quit and Reopen**.

### Fixed
- Settings could say Input Monitoring was needed while it was already granted, and the other way round. Without the permission, macOS still lets the app listen to modifier keys but drops key presses, so the app now checks what it actually receives.
- Esc, Delete, Home, End and Page Up/Down are shown as symbols instead of blank in recorded shortcuts.

## [0.8.0] - 2026-12-13

### Added
- Mac app: the Show Pad shortcut gets a trigger menu beside it: **Press**, **Double-tap**, **Triple-tap** or **Long press**.
- Shortcuts can be modifier keys alone, such as double-tapping ⌘ or holding right ⌥. Taps only count when nothing else is pressed, so ⌘C never counts as a tap of ⌘.
- **Left and right keys are different** makes only the side you recorded count, such as right ⌥.
- Shortcuts other than a plain press need Input Monitoring. Settings says so and offers **Allow…**, and the app picks up the permission once it's granted.
- Unit tests for shortcut detection (`swift test --package-path macos`, also run by `make test`).

### Changed
- Settings is split into **Sharing** and **General** tabs.
- The saved shortcut moves to a new format. A shortcut saved by an earlier version carries over.

## [0.7.0] - 2026-12-13

### Added
- Browse Folder: `-browse <folder>` serves a read-only page at `/browse/` that lists the folder and its subfolders, with downloads. It replaces a separate `python -m http.server`.
- Access goes through Go's `os.Root`, so nothing outside the folder is reachable, including through symlinks. Hidden files are left out of listings and refused at their URLs unless `-browse-hidden` is set. With browsing off, listings and direct links both return 404.
- The pad's footer shows a **Browse** link while a folder is shared (`GET /config` tells the page).
- Mac app: a **Browse Folder** section in Settings (folder picker, hidden files), the shared folder shown in the menu, and **Open Browse Page** in the menu and the pad window's ⋯ menu. A folder that has gone missing gets a clear message instead of a silent failure.

### Fixed
- The Mac app's Settings window opened as a bare title bar, with no settings visible. It has been broken since 0.4.0.
- The QR window cut off its explanation when there's no LAN link to show.

## [0.6.0] - 2026-12-13

### Added
- Shared files: drop files on the pad or use **Add files…**, from any device. Uploads show progress and can be canceled. Finished files appear in a **Shared files** list on every device, with **Download** and **Remove**.
- Files are stored in their own folder (`-files-dir`, default `~/.lanpad-files`) under server-generated IDs, so uploaded names never choose a path on the host. Downloads always save as attachments and are never shown as pages.
- Limits per file and in total (`-max-file-mb`, `-max-total-mb`) are checked before any bytes are sent. Files expire after `-keep-files` (default 24 hours). Interrupted uploads are cleaned up right away and again at startup.
- Upload errors say what to do: too big, not enough room (with Retry once space is freed), connection lost (Retry), and folders (zip them first).
- The Mac app's pad window supports **Add files…** with a file picker, and saves downloads to the Downloads folder, renaming instead of overwriting.

### Changed
- The pad's status, Retry and Copy text moved into a slim footer, together with **Add files…**, so they no longer cover the text or the file list.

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

[Unreleased]: https://github.com/chrstphr84/LANning-Pad/compare/v0.22.0...HEAD
[0.22.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.21.0...v0.22.0
[0.21.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.20.0...v0.21.0
[0.20.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.19.0...v0.20.0
[0.19.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.18.0...v0.19.0
[0.18.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.17.0...v0.18.0
[0.17.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.16.0...v0.17.0
[0.16.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.15.0...v0.16.0
[0.15.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.14.0...v0.15.0
[0.14.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.13.0...v0.14.0
[0.13.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.12.1...v0.13.0
[0.12.1]: https://github.com/chrstphr84/LANning-Pad/compare/v0.12.0...v0.12.1
[0.12.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.8.1...v0.9.0
[0.8.1]: https://github.com/chrstphr84/LANning-Pad/compare/v0.8.0...v0.8.1
[0.8.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.7.0...v0.8.0
[0.7.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.4.1...v0.5.0
[0.4.1]: https://github.com/chrstphr84/LANning-Pad/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/chrstphr84/LANning-Pad/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/chrstphr84/LANning-Pad/releases/tag/v0.1.0
