# The version lives in the VERSION file, which main.go embeds.
LDFLAGS := -s -w
GOBUILD := CGO_ENABLED=0 go build -trimpath -ldflags "$(LDFLAGS)"
PREFIX  ?= /usr/local

.PHONY: build all mac app clean install install-app test release-assets publish-release

# Go server tests plus the page's sync-engine tests (needs Node 20+).
test:
	go vet ./...
	go test ./...
	node --test test/pad.test.js test/files.test.js test/links.test.js test/refresh.test.js
	swift test --package-path macos

# Binary for this machine.
build:
	$(GOBUILD) -o bin/lanpad .

# Every supported platform, in dist/.
all: mac
	GOOS=linux   GOARCH=amd64 $(GOBUILD) -o dist/lanpad-linux-amd64 .
	GOOS=linux   GOARCH=arm64 $(GOBUILD) -o dist/lanpad-linux-arm64 .
	GOOS=windows GOARCH=amd64 $(GOBUILD) -o dist/lanpad-windows-amd64.exe .

# One macOS binary that runs on both Apple silicon and Intel.
mac:
	GOOS=darwin GOARCH=arm64 $(GOBUILD) -o dist/lanpad-darwin-arm64 .
	GOOS=darwin GOARCH=amd64 $(GOBUILD) -o dist/lanpad-darwin-amd64 .
	lipo -create -output dist/lanpad-macos dist/lanpad-darwin-arm64 dist/lanpad-darwin-amd64
	codesign --force --sign - dist/lanpad-macos

# macOS menu bar companion with the server bundled: dist/LANning Pad.app (needs Xcode).
app:
	macos/build-app.sh

# Quits the running app, replaces the copy in /Applications, and reopens it if it was running.
install-app: app
	macos/install-app.sh

# Everything a GitHub release carries, in dist/: the zipped app, lanpad for each platform, SHA256SUMS,
# and SHA256SUMS.sig, signed with the release key in ~/.config/lanning-pad (see release/signsums).
release-assets: all app
	cd dist && rm -f LANning-Pad.zip && ditto -c -k --keepParent "LANning Pad.app" LANning-Pad.zip
	cd dist && shasum -a 256 LANning-Pad.zip lanpad-macos lanpad-linux-amd64 lanpad-linux-arm64 lanpad-windows-amd64.exe > SHA256SUMS
	go run ./release/signsums dist/SHA256SUMS

# Creates the GitHub release for the current VERSION tag with the assets and changelog notes.
publish-release: release-assets
	macos/publish-release.sh

install: build
	install -m 0755 bin/lanpad $(PREFIX)/bin/lanpad

clean:
	rm -rf bin dist macos/.build
