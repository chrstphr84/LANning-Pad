# LANning Pad Manual

LANning Pad is one shared text pad, plus file handoff, for devices on the same network: a phone, a tablet, a test machine you erase often, another computer. One machine hosts it. Every other device opens a web page, with nothing to install on them.

There are two ways to host it, and they do the same job:

- **The Mac app** (`LANning Pad.app`) lives in the menu bar, with a pad window, Settings and a QR code.
- **The command-line tool** (`lanpad`) runs on macOS, Linux or Windows without the app. You start it in a terminal, and it prints the addresses to open.

Don't run both on the same port at once.

- [The pad](#the-pad)
- [Shared files](#shared-files)
- [Browse Folder](#browse-folder)
- [Keeping it private](#keeping-it-private)
- [The Mac app](#the-mac-app)
- [Installing and updating](#installing-and-updating)
- [The command-line tool](#the-command-line-tool)
- [Troubleshooting](#troubleshooting)

## The pad

Open the host's address (for example `http://192.168.1.10:8001`) in any browser. Everyone sees the same text, and changes sync about once a second. The text is saved on the host, by default in `~/.lanpad.txt`.

- The status in the bottom corner says **Saving…**, **Saved to host** or **Unsaved**. If the host can't be reached, your text stays in the page and saves when the host is back.
- If two devices edit at once, the second to save sees a banner and chooses **Keep my version** or **Load host copy**. Nothing is overwritten without that choice.
- **Copy text** copies the whole pad, which is handy on a phone.
- **Auto-refresh (optional)**: a page keeps the version it opened with, so pages left open on other devices miss changes from an update until they're reloaded. `-auto-refresh 30m`, or **Reload open pads every** in **Settings › Sharing › Auto-Refresh**, has open pads reload themselves that often. A page waits until its text is saved, no upload is listed and nobody has typed for 10 seconds, and skips the reload if the host can't be reached. The cursor and scroll position stay where they were.
- **Links**: web addresses typed or pasted in the pad (starting with `http://`, `https://` or `www.`) are underlined. ⌘-click one on a Mac, or Ctrl-click on Windows and Linux, to open it in a new tab. A plain click still puts the cursor in the link so you can edit it. In the Mac app, links open in the browser chosen in **Settings › General**, and right-clicking a link adds **Open Link** and **Copy Link** to the menu. Phones and tablets show the underline but can't open links from the pad.

### History

Once the pad has gone 5 seconds without a change, the host adds its text to the end of `~/.lanpad-history.txt`, under a line with the date and time:

```
--- 2026-12-14 10:32:05 ---
the pad's text at that moment
```

So text that was later overwritten or cleared can be found again. An unchanged or empty pad isn't recorded twice. The file keeps the last 1,000 lines, dropping the oldest entries first. Like the pad, only you can read it.

- In the app: **Settings › Sharing › History** turns it off or on, sets the limit, and **Open History** opens the file.
- On the command line: `-history-lines 5000` for a longer history, `-history-lines 0` for none, and `-history <file>` for another file.
- Text replaced within 5 seconds of being typed or pasted isn't recorded, so typing doesn't fill the file.

## Shared files

Drag files onto the pad, or use **Add files…** (on a phone, that's the way). They appear under **Shared files** on every device, with **Download** and **Remove**. Removing a file removes it for everyone, so it asks for a second click. With two or more files, **Remove All** clears the list, and **Select** adds checkboxes so you can tick several and remove them together. Each still asks for a second click.

- Files are kept apart from the pad text and from your own folders, in `~/.lanpad-files`, under random names, so a file's name can't write anywhere else on the host.
- Limits: 1 GB per file, 4 GB in total. Files are removed after 24 hours. All three are adjustable on the command line.
- While a file uploads, room for all of it is set aside. An upload that's cut off is deleted and its room freed. To also drop uploads that stall with the connection still open, such as from a phone that suspended the browser, set `-upload-timeout 1m` or **Drop an upload that stalls for** in **Settings › Sharing › Uploads**. Only silence counts: a slow upload that keeps sending is never dropped.
- Folders can't be shared directly. Zip them first.

## Browse Folder

The host can list one folder read-only, with downloads, at `/browse/`. It replaces running `python -m http.server` next to the pad. A **Browse** link appears in the pad's footer while a folder is shared.

- Subfolders open, and files download when clicked. Nothing on the page can change, upload or delete files.
- Nothing outside the folder is reachable, including through symlinks.
- Hidden files (names starting with `.`) are left out unless you include them.
- With browsing off, the page and every link into it return "not found".

Turn it on in the app under **Settings › Sharing › Browse Folder**, or with `lanpad -browse ~/Builds`.

## Keeping it private

The pad uses plain HTTP: text, files and the password travel unencrypted. Use it on networks you trust, such as your home or lab network, not shared or public Wi-Fi.

- **Password.** With a password, browsers show a sign-in prompt. Leave the username blank and enter the password. Links and QR codes never include it.
- **Limit password guesses (optional).** With `-max-password-tries 5`, or **Lock out a device after** in **Settings › Sharing › Access**, a device that enters 5 different wrong passwords is locked out. It sees "Too many wrong passwords" and can't open the pad, even with the right password, until you let it try again:
  - In the app, an alert asks when it happens. **Locked Out** in the menu lists locked devices, with **Unlock** for each.
  - With `lanpad`, type `unlock` and press Return in its window (`unlock 192.168.1.20` or `unlock all` when several are locked; `locked` lists them).

  Retyping the same wrong password counts once, so a tab left open after you change the password doesn't lock its device. A correct password starts the count over. This computer itself is never locked out, and stopping sharing unlocks everyone.
- **This machine only.** Limits the pad to the host itself (`-bind 127.0.0.1`, or **This Mac only** in the app).
- **Stop automatically.** Sharing can stop after a period with no activity, or after a fixed time. Activity means editing, sharing or downloading a file, or browsing. An open pad that nobody touches doesn't count. Stopping disconnects every device.
- **Other websites can't reach the pad.** A web page you visit could otherwise try to read the pad, or quietly replace its text, through your browser. LANning Pad refuses both:
  - It only answers to addresses it knows: IP addresses (including Tailscale's `100.x` addresses), `localhost`, and this computer's own name. If you open the pad by another name, such as a Tailscale MagicDNS name (`mymac.tail1234.ts.net`) or your own DNS name, add it with `-allow-host`, or in the app under **Settings › Sharing › Other Names for This Mac**. `*.ts.net` allows every name in that domain. Any other name gets "LANning Pad doesn't answer to the name …".
  - It only accepts changes (saving text, adding or removing files) from its own page. Browsers mark where a request comes from, so this needs nothing from you, and scripts that use `curl` keep working.
- **See who's connected.** The app lists every device that has opened the pad, and `lanpad` prints a line when one connects.

## The Mac app

See [Installing and updating](#installing-and-updating). The first time sharing starts, macOS asks whether `lanpad` may accept incoming connections. Click **Allow**, or other devices can't connect.

### Menu bar and pad window

The menu bar icon is a small computer with a network cable on each side, and shows what sharing is doing:

| Icon | Meaning |
| --- | --- |
| Cables unplugged | Not sharing. |
| Cables plugged in | Sharing. |
| Arrows over the cables | The pad just changed, on any device. |
| Unplugged, red ✕ | Sharing couldn't start, for example because the port is taken. The menu says why. |

Hold the pointer over it to see the sharing status, the address, any error, and how many devices are connected.

It opens a menu with **Show Pad**, **Open in Browser**, **Copy LAN Link**, **Show QR Code…**, **Start/Stop Sharing**, **Settings…**, **About** and **Quit**.

The pad window has the same controls in its toolbar, including **Open in Browser** (the compass). On a MacBook with a full menu bar, macOS can hide the icon behind the camera notch, so everything also works from the window.

- **Add files…** opens a file picker, and **Download** saves to your Downloads folder.
- If the port is taken, for example by a `lanpad` started in a terminal you can't find, **Stop Other Server…** shows what holds the port and asks before stopping it.
- When several networks are available (Wi-Fi, Ethernet, VPN, virtual machines), **Share Address** in the menu chooses which address goes in links and QR codes.

### Connected devices

With **Settings › General › Show connected devices** on, the toolbar shows how many other devices are connected. Click it to see each device's type and browser, IP address, hostname and MAC address. The menu has the same list under **Devices**, with Copy commands.

- A device counts as connected while its pad is open. Devices stay in the list, with the time they were last seen, until sharing stops.
- Hostnames come from the network's reverse DNS, and MAC addresses from this Mac's ARP table, so either can be missing. Phones often use a private MAC address for each network.
- Devices that fail the password aren't listed.

### Settings

**Sharing.** These settings restart sharing when applied:

- port, **This Mac only**, and the pad file
- password, and **Lock out a device after** a number of wrong passwords
- **Other Names for This Mac**: extra names the pad answers to, such as a Tailscale name (see [Keeping it private](#keeping-it-private))
- Browse Folder
- **Auto-Refresh**: reload open pads on a timer (see [The pad](#the-pad))
- **Uploads**: drop an upload that sends nothing for a set time (see [Shared files](#shared-files))
- **Stop Sharing Automatically**: after no activity, after a fixed time, or both
- **History**: on or off, and how many lines to keep (see [History](#history))

**General**

- Start sharing, and show the pad, when the app opens.
- **Start at login.**
- **Keep the pad window on top of other apps**: the pad floats above other windows and appears on every Space.
- **Show LANning Pad in the Dock**: off by default, since the app lives in the menu bar. With the Dock icon, clicking it shows the pad.
- **Show connected devices.**
- **Open in Browser uses**: the system default browser (set in **System Settings › Desktop & Dock**), or one you pick from the browsers installed on this Mac.
- **Shortcut**: see below.

**⌘,** opens Settings from the pad window, or from the app menu when the Dock icon is on.

**Appearance** changes the pad window on this Mac. Other devices' browsers keep their own look.

- **Appearance**: System, Light or Dark, independent of the Mac's setting.
- **High contrast**: full-strength text and lines, bolder text, and thicker button borders.
- **Background color** and **Text color**: chosen with the macOS color picker. With only a background color, the text switches between dark and light to stay readable.
- **Transparency**: above 0% (up to 90%), the desktop and other windows show through the pad's background, while its text and buttons stay solid. **Blur** (Off to 100%) frosts what's behind, for easier reading; higher is softer.
- **Menu bar icon**: shows each state of the icon. **Blink when a device connects** flashes it when a new device opens the pad.
- **Restore Defaults** puts the pad window back to normal.

**Help** summarizes this manual and links to it.

### Show Pad shortcut

The default is ⌃⌥⌘L. To change it, open **Settings › General**, click the field, and press the keys:

- A combination must include ⌃, ⌥ or ⌘, so ordinary typing can't set it off.
- To use modifiers alone, press them and let go, for example ⌥, or ⌃⌥ together.
- Esc, the ↺ button, or a click elsewhere keeps the previous shortcut. Delete or ⓧ clears it.

The menu beside the field sets how it triggers: **Press**, **Double-tap**, **Triple-tap** or **Long press**. **Left and right keys are different** makes only the side you recorded count, for example right ⌥. The field then shows a small L or R under each modifier.

A plain press of a combination needs no permission. Every other kind needs **Input Monitoring**, which lets the app see key presses without changing them. The line under the field says whether the shortcut needs it and whether it's in effect, with **Allow…** when it's missing.

The app in front may play its alert sound when you press a key combination it doesn't use, once per press. To stop that, click the ⓘ beside "Input Monitoring is allowed." under the field, then **Stop the Sound…**, and allow LANning Pad in **System Settings › Privacy & Security › Accessibility**. LANning Pad then keeps the shortcut's own key presses from other apps; every other key goes through as usual. Modifier-only shortcuts don't cause the sound, so they don't need it.

Double- and triple-taps can be as far apart as your double-click speed in **System Settings › Mouse** (or **Trackpad**), between 0.35 and 0.6 seconds.

The app is signed without an Apple Developer certificate, so macOS treats each new build as a different app. After updating, if the line says Input Monitoring is needed even though the switch in **System Settings › Privacy & Security › Input Monitoring** is on:

1. Remove LANning Pad from that list with **−**.
2. Quit and reopen the app.
3. Click **Allow…** again.

## Installing and updating

### The install script

On macOS or Linux, one command installs the latest release:

```bash
curl -fsSL https://raw.githubusercontent.com/chrstphr84/LANning-Pad/main/install.sh | sh
```

On a Mac it installs **LANning Pad** in Applications (or `~/Applications` if Applications isn't writable) and `lanpad` in `/usr/local/bin`; on Linux, just `lanpad`. Add `sh -s -- --app-only` or `--cli-only` to install one of them, and set `LANPAD_BIN_DIR` to put `lanpad` elsewhere. Each download is checked against the release's `SHA256SUMS` before anything is installed; without that file, nothing is installed. A running copy of the app is quit, replaced and reopened. Files downloaded this way aren't marked as coming from the internet, so the app opens without the right-click step below.

### The Mac app

Or download `LANning-Pad.zip` from the [latest release](https://github.com/chrstphr84/LANning-Pad/releases/latest), unzip it, and open **LANning Pad**. Because the app isn't notarized by Apple, the first open needs a right-click on the app, then **Open**, then **Open** again.

If it's opened from anywhere other than Applications, the app offers to move itself there. When a copy is already in Applications, it quits that copy and replaces it, so you keep one copy and its settings.

From source, `make install-app` builds the app, quits the copy in Applications if it's running, replaces it, and reopens it.

**Check for Updates…** in the menu, the pad window's ⋯ menu, or **Settings › General › Updates** looks for a newer release on GitHub. If there is one, it lists a few highlights (the rest is summed up as improvements and bug fixes; **Release Notes** opens the full notes on GitHub) and offers **Install and Relaunch**, which downloads the new version, replaces this copy in place and reopens it. A download that isn't signed by the same certificate as the running copy, or has been changed since it was signed, is refused and nothing is installed. The app also checks on its own once a day. That check sends nothing about you or your devices; it reads the public release list.

### Keeping permissions across updates

macOS remembers permissions such as Input Monitoring for one specific signature. The app is signed without an Apple Developer certificate, so each build has a new signature, and after an update you may need to allow Input Monitoring again (see [Show Pad shortcut](#show-pad-shortcut)).

When you build from source, a local signing certificate avoids this: run `macos/make-signing-cert.sh` once. It creates "LANning Pad Local Signing" in your login keychain, and every later `make app` is signed with it, so permissions carry over between your builds. It's trusted only on that Mac. Setup steps and troubleshooting: [docs/SIGNING-SETUP.md](docs/SIGNING-SETUP.md).

### The command-line tool

```
lanpad -check-update     say whether a newer release is available
lanpad -update           download it and replace this lanpad
```

`lanpad -update` installs a new version only if the release's `SHA256SUMS` carries a valid signature from LANning Pad's release key, built into `lanpad`, and the download matches it. Otherwise it stops and leaves the current version in place.

If `lanpad` is in a folder you can't write to, such as `/usr/local/bin`, run `sudo lanpad -update`. On Windows, the old version is kept beside the new one as `lanpad.exe.old`, and is removed by the next update.

## The command-line tool

`lanpad` is the same server, without the app. Run `lanpad --help` for every option. It needs no installation beyond the single binary.

```
lanpad                                   share on port 8001 to the whole network
lanpad -open                             also open the pad in this machine's browser
lanpad -password mysecret                require a password (or set LANPAD_PASSWORD)
lanpad -max-password-tries 5             lock out a device after 5 wrong passwords
lanpad -bind 127.0.0.1                   only this machine can connect
lanpad -allow-host mymac.tail1234.ts.net also answer to a Tailscale (or other) name
lanpad -port 9000 -file ~/notes/pad.txt  another port and pad file
lanpad -browse ~/Builds                  also list ~/Builds read-only at /browse/
lanpad -idle-timeout 30m                 stop after 30 minutes with no activity
lanpad -max-duration 4h                  stop 4 hours after starting
lanpad -keep-files 0                     keep shared files until removed (default 24h)
lanpad -upload-timeout 1m                drop an upload that sends nothing for a minute
lanpad -auto-refresh 30m                 reload open pad pages every 30 minutes
lanpad -quiet                            don't print a line when a device connects
lanpad -history-lines 5000               keep a longer history of earlier pad text
lanpad -version
lanpad -update                           install the latest release over this binary
```

Options can be written with one dash or two (`-open` or `--open`). Durations use Go's format: `90s`, `30m`, `4h`, `1h30m`.

| Option | Default | What it does |
| --- | --- | --- |
| `-port` | `8001` | Port to listen on. |
| `-bind` | `0.0.0.0` | Address to listen on. `127.0.0.1` means this machine only. |
| `-file` | `~/.lanpad.txt` | File the pad is saved to. |
| `-password` | `$LANPAD_PASSWORD` | Require this password. Prefer the environment variable: a flag is visible to other users through `ps`. |
| `-max-password-tries` | `0` (no limit) | With a password, lock out a device after this many different wrong passwords until you type `unlock`. See [Keeping it private](#keeping-it-private). |
| `-allow-host` | none | Also answer to this name, such as a Tailscale name. Repeat it or separate names with commas; `*.ts.net` allows a whole domain. IP addresses, `localhost` and this computer's own name always work. |
| `-open` | off | Open the pad in this machine's browser after starting. |
| `-files-dir` | `~/.lanpad-files` | Folder shared files are kept in. |
| `-max-file-mb` | `1024` | Largest file that can be shared, in MB. |
| `-max-total-mb` | `4096` | Total size of all shared files, in MB. |
| `-keep-files` | `24h` | Remove shared files after this long. `0` keeps them until removed. |
| `-auto-refresh` | off | Reload open pad pages this often (at least `1m`), so they pick up a newer page after an update. A page waits until its text is saved and nobody is typing, and skips the reload if it can't reach the host. |
| `-upload-timeout` | off | Drop an upload that sends nothing for this long, and free the room it held. A slow upload that keeps sending is never dropped. |
| `-browse` | off | Share this folder read-only at `/browse/`. |
| `-browse-hidden` | off | Include hidden files on the Browse page. |
| `-idle-timeout` | off | Stop after this long with nothing edited, shared, downloaded or browsed. |
| `-max-duration` | off | Stop this long after starting. |
| `-quiet` | off | Don't print a line when a new device connects. |
| `-history` | `~/.lanpad-history.txt` | File earlier versions of the pad are kept in. |
| `-history-lines` | `1000` | Most lines the history keeps, oldest dropped first. `0` turns history off. |
| `-version` | | Print the version and exit. |
| `-check-update` | | Say whether a newer release is on GitHub, then exit. |
| `-update` | | Download the latest release, replace this binary, then exit. |

While it runs, `lanpad` prints a line for each device that connects, with its address, type and browser, and its hostname and MAC address when available. Press Ctrl+C to stop.

On macOS, the first run asks whether to allow incoming connections. Click **Allow**. A binary downloaded or AirDropped to another Mac is quarantined by Gatekeeper. Clear it with `xattr -d com.apple.quarantine lanpad`.

## Troubleshooting

- **Other devices can't connect.** Check that both are on the same network, that macOS allowed incoming connections for `lanpad` (System Settings › Network › Firewall › Options), and that **This Mac only** is off. Guest Wi-Fi networks often block devices from reaching each other.
- **"Port … is already in use."** Another `lanpad` (or another program) holds the port. In the app, choose **Stop Other Server…**, or pick another port.
- **"Too many wrong passwords".** That device is locked out. On the computer sharing the pad, choose **Locked Out › Unlock** in the app's menu, or type `unlock` in the `lanpad` window. Stopping and starting sharing also unlocks it.
- **"LANning Pad doesn't answer to the name …".** You opened the pad by a name it doesn't know, such as a Tailscale name. Add the name with `-allow-host`, or in **Settings › Sharing › Other Names for This Mac**, or open the pad by its IP address.
- **A download says "network error" or "check internet connection".** The page belongs to a server that has stopped. Reload the page, or open the current address from the app.
- **The shortcut doesn't work.** See [Show Pad shortcut](#show-pad-shortcut). Some apps turn on Secure Keyboard Entry (Terminal's setting, some password managers and password fields), which hides key presses from every app until it's turned off. Plain key combinations aren't affected.
- **Diagnosing a shortcut.** Run `defaults write io.github.chrstphr84.lanningpad debugShortcuts -bool true`, then quit and reopen the app, and try the shortcut. Then run `log show --last 5m --predicate 'subsystem == "io.github.chrstphr84.lanningpad"'` to see what the app received.
