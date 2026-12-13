# Roadmap

1. **Reliable text sync** — done in 0.3.0: save status, retry with backoff, conflict handling, Copy text, `-open`.
2. **macOS menu bar app** — done in 0.4.0–0.5.0: supervised server, pad window, QR code, Copy LAN Link, address picker, Show Pad shortcut, Start at Login, Stop Other Server.
3. **Two-way file handoff** — done in 0.6.0: drop or pick files on the pad page from any device. They go to a staging folder, separate from the pad text and from any host folder, and show up in a **Shared files** list with download and remove.
4. **Browse Folder** — done in 0.7.0: an opt-in, read-only page listing one folder the host picks in Settings, to replace a separate `python -m http.server`. Access stays inside that folder, symlinks included, and turning it off closes listings and direct links alike.
5. **Advanced shortcuts** — after the Settings work in step 4. Shortcut fields get a trigger menu to their right: **Press**, **Double-tap**, **Triple-tap**, **Long press**. Supported:
   - Modifier-only triggers, such as double-tapping ⌘ or holding ⌥.
   - Multi-tap and long press of an ordinary key or key combination.
   - Telling left and right modifiers apart, such as right ⌥ only.

   Carbon hot keys can't do most of this, so it needs an event tap (Accessibility permission) or `NSEvent` global monitors.

SSH is out of scope.
