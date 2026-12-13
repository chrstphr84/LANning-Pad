# LANning Pad

One shared text box for machines on the same network. Run `lanpad` on one machine, then open the URL it prints in a browser on any other machine. Text syncs both ways about once a second and is saved to `~/.lanpad.txt`.

The status in the bottom corner shows **Saving…**, **Saved to host**, or **Unsaved**. If the host can't be reached, your text stays in the page and saves when the host is back. If two devices edit at once, the second one to save sees a banner and chooses **Keep my version** or **Load host copy**. Nothing is overwritten without that choice. **Copy text** copies the whole pad, which is handy on a phone.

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
```

On first launch, macOS asks whether to allow incoming connections. Click **Allow**.

## Password

Without a password, anyone on the network can read and edit the pad. With `-password` (or the `LANPAD_PASSWORD` environment variable), browsers show a sign-in prompt. Leave the username blank or type anything, and enter the password. The browser remembers it until it quits.

Prefer the environment variable: a `-password` flag is visible to other users of the same machine through `ps`.

The connection is plain HTTP, so the password and the pad's text travel unencrypted. That's fine on a home or lab network you trust, but not on shared or public Wi-Fi.

## Versioning

The current version is in `VERSION`, and changes are recorded in `CHANGELOG.md`. To release:

1. Move the `[Unreleased]` changelog entries under a new version heading and update the compare links at the bottom.
2. Update `VERSION` to match.
3. Commit, then tag and push: `git tag vX.Y.Z && git push origin main vX.Y.Z`.

## Build

Requires Go 1.26+. `make test` also needs Node 20+ for the page's sync tests.

```
make test      # Go server tests + sync-engine race tests (test/pad.test.js)
make build     # bin/lanpad for this machine
make mac       # dist/lanpad-macos (universal: Apple silicon + Intel, ad-hoc signed)
make all       # mac + Linux amd64/arm64 + Windows amd64 in dist/
sudo make install   # copies bin/lanpad to /usr/local/bin
```

A binary copied to another Mac by download or AirDrop gets quarantined by Gatekeeper. Clear the quarantine with `xattr -d com.apple.quarantine lanpad`. Copying with `scp` or a USB drive doesn't add the quarantine.
