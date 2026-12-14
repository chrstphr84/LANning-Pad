# Roadmap

1. **Reliable text sync** — done in 0.3.0: save status, retry with backoff, conflict handling, Copy text, `-open`.
2. **macOS menu bar app** — done in 0.4.0–0.5.0: supervised server, pad window, QR code, Copy LAN Link, address picker, Show Pad shortcut, Start at Login, Stop Other Server.
3. **Two-way file handoff** — done in 0.6.0: drop or pick files on the pad page from any device. They go to a staging folder, separate from the pad text and from any host folder, and show up in a **Shared files** list with download and remove.
4. **Browse Folder** — done in 0.7.0: an opt-in, read-only page listing one folder the host picks in Settings, to replace a separate `python -m http.server`. Access stays inside that folder, symlinks included, and turning it off closes listings and direct links alike.
5. **Advanced shortcuts** — done in 0.8.0: a trigger menu beside the shortcut field (**Press**, **Double-tap**, **Triple-tap**, **Long press**), modifier-only shortcuts, and left/right modifiers. Plain presses still use a Carbon hot key; the rest use a listen-only event tap, which needs Input Monitoring.
6. **Who's connected, and when to stop** — done in 0.9.0: connected devices (IP, device, hostname, MAC) in the app and the CLI, stop after inactivity or a time limit, floating pad, Dock icon option, About, Help, `--help`, and a manual.
7. **Appearance** — done in 0.10.0: light/dark/system, colors, opacity and blur, high contrast for the pad window, and a menu bar icon drawn from the app icon.
8. **Install and update** — done in 0.11.0: move to Applications, an installer that quits and replaces the running app, Check for Updates in the app, `lanpad -update`, and an optional local signing identity so permissions survive updates.
9. **Status icon, history, see-through pad** — done in 0.12.0: a menu bar icon that shows not sharing, sharing, syncing and errors; `~/.lanpad-history.txt`; transparency instead of opacity; Settings ⌘, in the app menu.

Ideas, not scheduled:
- Sign the app with a stable (Apple Development) identity, so macOS keeps Input Monitoring, Downloads and folder permissions across updates.

SSH is out of scope.
