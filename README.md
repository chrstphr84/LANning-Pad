# LANning Pad
<img width="3600" height="741" alt="lp-banner" src="https://github.com/user-attachments/assets/4c9b1c42-4233-4a02-8060-235e9a20f74e" />

One shared text box for machines on the same network. Run `lanpad` on one machine, then open the URL it prints in a browser on any other machine. Text syncs both ways about once a second and is saved to `~/.lanpad.txt`.

## Install

On a Mac, this installs the menu bar app in Applications and the `lanpad` command in `/usr/local/bin`. On Linux it installs `lanpad`.

```bash
curl -fsSL https://raw.githubusercontent.com/chrstphr84/LANning-Pad/main/install.sh | sh
```

- `sh -s -- --app-only` or `sh -s -- --cli-only` installs just one of them. `LANPAD_BIN_DIR=~/bin` puts `lanpad` somewhere else.
- It downloads the [latest release](https://github.com/chrstphr84/LANning-Pad/releases/latest) and checks each file against the release's `SHA256SUMS`, and stops if that file is missing. If the app is running, it quits it, replaces it and reopens it.
- Installing in `/usr/local/bin` may ask for your administrator password.
- The other devices need nothing: they open the pad in a browser.
- On Windows, download `lanpad-windows-amd64.exe` from the latest release.

After that, **Check for Updates…** in the app and `lanpad -update` keep it current.

### "Possible Malware, Paste Blocked" in Terminal

The first time you paste a command into Terminal on a Mac, macOS may stop it with **Possible Malware, Paste Blocked**. That includes the install command above, or a command copied from the pad on another machine. This is a macOS safeguard against scams that get people to paste harmful commands, and LANning Pad can't turn it off. If you trust the command, choose **Paste Anyway**. Once you've done that, Terminal doesn't ask again.

<img src="docs/images/terminal-paste-warning.png" width="300" alt="macOS Terminal dialog: Possible Malware, Paste Blocked, with Paste Anyway and Don't Paste buttons">

The status in the bottom corner shows **Saving…**, **Saved to host**, or **Unsaved**. If the host can't be reached, your text stays in the page and saves when the host is back. If two devices edit at once, the second one to save sees a banner and chooses **Keep my version** or **Load host copy**. Nothing is overwritten without that choice. **Copy text** copies the whole pad, which is handy on a phone. Web addresses in the pad are underlined: ⌘-click (Ctrl-click on Windows and Linux) opens one, and in the Mac app, right-click has **Open Link** and **Copy Link**.

The full guide to the app and the command-line tool is in **[MANUAL.md](MANUAL.md)**. `lanpad --help` lists every option.

## Run

```
lanpad                 # serves on port 8001, all interfaces
lanpad -port 9000
lanpad -file ~/notes/pad.txt
lanpad -bind 127.0.0.1 # this machine only
lanpad -open           # also open the pad in this machine's browser
lanpad -password 'correct horse'
LANPAD_PASSWORD='correct horse' lanpad
lanpad -version
lanpad -keep-files 0   # keep shared files until removed (default: 24h)
lanpad -upload-timeout 1m # drop an upload that sends nothing for a minute
lanpad -auto-refresh 30m  # reload open pad pages every 30 minutes
lanpad -browse ~/Builds # also share this folder read-only at /browse/
lanpad -idle-timeout 30m # stop after 30 minutes with nothing edited, shared or downloaded
lanpad -max-duration 4h  # stop 4 hours after starting
lanpad -history-lines 0  # don't keep ~/.lanpad-history.txt (default: last 1,000 lines)
lanpad --help          # every option, with examples
lanpad -update         # replace this binary with the latest release
```

While it runs, `lanpad` prints a line when a device connects: its IP address, device type and browser, and hostname and MAC address when the network provides them (`-quiet` turns this off).

On first launch, macOS asks whether to allow incoming connections. Click **Allow**.

## Shared files

Drag files onto the pad, or use **Add files…** (the way to do it on a phone). They appear under **Shared files** on every device once fully uploaded, with **Download** and **Remove**. Removing a file removes it for everyone, so it asks for a second click. With two or more files, **Remove All** clears the list, and **Select** adds checkboxes so you can tick several and remove them together. Each still asks for a second click. Dragging text still drops it into the pad as text.

- Files are stored in `~/.lanpad-files` (`-files-dir`), separate from the pad text and from your own folders. They're saved under random names. The original name is only shown and used for downloads, so a file's name can't write anywhere else on the host.
- Limits: 1 GB per file (`-max-file-mb`) and 4 GB in total (`-max-total-mb`). Files are removed after 24 hours (`-keep-files`, `0` keeps them until removed). Interrupted uploads are deleted. To also drop uploads that stall with the connection open, use `-upload-timeout 1m` (or **Settings › Sharing › Uploads** in the app).
- Folders can't be shared directly. Zip them first.
- Shared files use the same password as the pad. Like the text, they travel unencrypted over plain HTTP, so share only what's fine on your network.

## Browse Folder

`-browse <folder>` adds a read-only page listing that folder, in place of running `python -m http.server` alongside the pad. The pad shows a **Browse** link in its footer only while a folder is shared.

- Subfolders can be opened, and files download when clicked. Nothing on the page can change, upload, or delete files in the folder.
- Access is confined to the folder, including symlinks: a link that points outside it is left out of listings and refused at its URL.
- Hidden files (names starting with `.`) are left out and refused at their direct URLs too, unless you add `-browse-hidden`.
- Without `-browse`, the page and every link into it return "not found".
- It uses the same password as the pad.

## macOS menu bar app (optional)

`LANning Pad.app` runs the same server from the menu bar, so you don't need Terminal. It's optional: the `lanpad` command works on its own, and both serve the same page and the same `~/.lanpad.txt`. Don't run both at once on the same port. The app tells you if the port is taken.

- **Show Pad** opens the pad in its own window. Closing the window keeps sharing on. The default global shortcut is ⌃⌥⌘L. Change it in **Settings › General**: click the field, then press a key combination or modifier keys alone (Esc, ↺ or clicking elsewhere reverts; Delete or ⓧ clears), and pick **Press**, **Double-tap**, **Triple-tap** or **Long press** from the menu beside it. Tick **Left and right keys are different** to make, for example, only the right ⌥ count; the field then shows a small L or R under each modifier. The line under the field says whether the shortcut needs Input Monitoring and whether it's in effect.
- A plain press of a key combination needs no permission. Every other shortcut (taps, long press, modifiers alone, or left/right only) needs **Input Monitoring**, which lets the app see key presses but not change them. Settings shows an **Allow…** button when it's needed. With such a shortcut, the app in front may beep at each press; the ⓘ under the field has **Stop the Sound…**, which asks for Accessibility so LANning Pad can keep just the shortcut's key presses from other apps. Because the app is ad-hoc signed, macOS sees each new build as a different app: after updating, if the shortcut stops working while the switch in **System Settings › Privacy & Security › Input Monitoring** is still on, remove the LANning Pad entry with **−**, quit and reopen the app, and click **Allow…** again.
- **Open in Browser** (the system default browser, or another one picked in **Settings › General**), **Copy LAN Link** and **Show QR Code…** (scan it from a phone). Links and QR codes never include the password.
- When the Mac has several networks (Wi-Fi, Ethernet, VPN, virtual machine networks), choose which address goes in links and QR codes.
- If the port is already taken, for example by a `lanpad` you started in a Terminal window you can't find, choose **Stop Other Server…**. The app shows which process holds the port and asks before stopping it, then starts sharing. It only sees your own processes, and it won't force-quit a program that isn't a LANning Pad server.
- **Stop Sharing** stops the server. Quitting the app also stops it, and so does the app crashing.
- The pad window has its own toolbar with the sharing status, **Start/Stop Sharing**, **Copy LAN Link**, **Open in Browser**, **Show QR Code**, and a **⋯** menu for the rest. On a MacBook with a full menu bar, macOS can hide the app's icon behind the camera notch, so everything works from the window too. To bring the icon back, ⌘-drag it further right, or remove a few other menu bar items.
- In the pad window, **Add files…** opens a file picker, and **Download** saves to your Downloads folder. The first download makes macOS ask whether LANning Pad may use the Downloads folder.
- **Browse Folder** in Settings picks the folder to share and whether to include hidden files. The menu then shows which folder is shared, and **Open Browse Page**. If the folder is in Documents, Desktop or Downloads, macOS asks once whether LANning Pad may read it.
- **Devices**: the toolbar shows how many other devices are connected. Click it for each one's IP address, hostname and MAC address. The menu lists them too. Turn this off in Settings › General.
- **Stop Sharing Automatically** (Settings › Sharing): after a period with no activity, or after a fixed time. An open pad nobody uses doesn't count as activity.
- **Keep the pad window on top** and **Show in the Dock** are in Settings › General. **About LANning Pad** is in the menu and the pad window's ⋯ menu. **Settings › Help** summarizes the manual.
- **Appearance** (Settings tab): System/Light/Dark, background and text colors with the macOS color picker, see-through transparency with adjustable blur, and high contrast.
- **Menu bar icon**: a small computer with network cables, unplugged when not sharing, plugged in while sharing, with arrows when the pad changes and a red ✕ when sharing couldn't start. It flashes when a device connects. Hold the pointer over it for the status.
- **History**: earlier versions of the pad are kept in `~/.lanpad-history.txt` (last 1,000 lines by default), so overwritten text can be found again. Settings › Sharing changes or turns it off.
- **⌘,** opens Settings from the pad window, or from the app menu when the Dock icon is on.
- **Settings** has four tabs. **Sharing**: port, **This Mac only**, the pad file, password and Browse Folder. **General**: start sharing and show the pad when the app opens, an opt-in **Start at login**, window and Dock options, connected devices, and the Show Pad shortcut. **Help**: a summary with links to the manual.

The [install script](#install) is the easiest way to get it. To build it yourself, run `make app` (needs Xcode 16 or later) and install it with `make install-app`, or copy `dist/LANning Pad.app` to `/Applications`. A copy downloaded in a browser isn't notarized by Apple, so the first time, right-click it and choose **Open**. The first time sharing starts, macOS asks whether `lanpad` may accept incoming connections. Click **Allow**, or other devices can't connect.

The app stores the password in `~/Library/Application Support/LANning Pad/password`, readable only by you, rather than in the Keychain. An ad-hoc-signed app gets a new code identity with every build, so a Keychain item would trigger an access prompt after each update. The pad's text is itself a plain owner-only file, so this gives it the same protection.

## Password

Without a password, anyone on the network can read and edit the pad. With `-password` (or the `LANPAD_PASSWORD` environment variable), browsers show a sign-in prompt. Leave the username blank or type anything, and enter the password. The browser remembers it until it quits.

To stop guessing, add `-max-password-tries 5` (or set **Lock out a device after** in the app's Settings). A device that enters 5 different wrong passwords is locked out until you type `unlock` in the `lanpad` window, or choose **Locked Out › Unlock** in the app's menu.

Prefer the environment variable: a `-password` flag is visible to other users of the same machine through `ps`.

Other websites can't read or change the pad through your browser, with or without a password. The pad only answers to IP addresses, `localhost` and the computer's own name. To open it by another name, such as a Tailscale name, add the name with `-allow-host mymac.tail1234.ts.net`, or in the app under **Settings › Sharing › Other Names for This Mac**.

The connection is plain HTTP, so the password and the pad's text travel unencrypted. That's fine on a home or lab network you trust, but not on shared or public Wi-Fi.

## Versioning

The current version is in `VERSION`, and changes are recorded in `CHANGELOG.md`. To release:

1. Move the `[Unreleased]` changelog entries under a new version heading and update the compare links at the bottom.
2. Update `VERSION` to match.
3. Commit, then tag and push: `git tag vX.Y.Z && git push origin main vX.Y.Z`.
4. `make publish-release` creates the GitHub release that the app's **Check for Updates…** and `lanpad -update` install from. It signs `SHA256SUMS` with the release key in `~/.config/lanning-pad/release-signing.key`, and refuses an app that isn't signed with "LANning Pad Local Signing".

Both keys stay on the release Mac; back them up. Installed copies only accept updates signed by them: the app checks a new version's code signature against its own, and `lanpad` checks `SHA256SUMS.sig` against the public key in `update.go` (`release/signsums -generate` makes a key, once). Lose either, and existing copies refuse new releases until they're reinstalled by hand.

## Build

Requires Go 1.26+. `make test` also needs Node 20+ for the page's sync tests.

```
make test      # Go server tests + sync-engine race tests (test/pad.test.js)
make app       # dist/LANning Pad.app: menu bar app with the server bundled (needs Xcode)
make build     # bin/lanpad for this machine
make mac       # dist/lanpad-macos (universal: Apple silicon + Intel, ad-hoc signed)
make all       # mac + Linux amd64/arm64 + Windows amd64 in dist/
make install-app    # quits the app, replaces /Applications/LANning Pad.app, reopens it
sudo make install   # copies bin/lanpad to /usr/local/bin
make release-assets # dist/LANning-Pad.zip plus every lanpad binary
make publish-release # GitHub release for the pushed VERSION tag, notes from CHANGELOG.md
```

`macos/make-signing-cert.sh` creates a local signing identity once. Builds signed with it keep macOS permissions such as Input Monitoring across updates; ad-hoc builds don't. Setup steps and troubleshooting are in [docs/SIGNING-SETUP.md](docs/SIGNING-SETUP.md).

A binary copied to another Mac by download or AirDrop gets quarantined by Gatekeeper. Clear the quarantine with `xattr -d com.apple.quarantine lanpad`. Copying with `scp` or a USB drive doesn't add the quarantine.
