# LANning Pad

One shared text box for machines on the same network. Run `lanpad` on one machine, then open the URL it prints in a browser on any other machine. Text syncs both ways about once a second and is saved to `~/.lanpad.txt`.

## Run

```
lanpad                 # serves on port 8001, all interfaces
lanpad -port 9000
lanpad -file ~/notes/pad.txt
lanpad -bind 127.0.0.1 # this machine only
lanpad -version
```

On first launch, macOS asks whether to allow incoming connections. Click **Allow**.

There is no authentication. Anyone on the network can read and edit the pad.

## Build

Requires Go 1.26+.

```
make build     # bin/lanpad for this machine
make mac       # dist/lanpad-macos (universal: Apple silicon + Intel, ad-hoc signed)
make all       # mac + Linux amd64/arm64 + Windows amd64 in dist/
sudo make install   # copies bin/lanpad to /usr/local/bin
```

A binary copied to another Mac by download or AirDrop gets quarantined by Gatekeeper. Clear the quarantine with `xattr -d com.apple.quarantine lanpad`. Copying with `scp` or a USB drive doesn't add the quarantine.
