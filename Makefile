# The version lives in the VERSION file, which main.go embeds.
LDFLAGS := -s -w
GOBUILD := CGO_ENABLED=0 go build -trimpath -ldflags "$(LDFLAGS)"
PREFIX  ?= /usr/local

.PHONY: build all mac clean install test

# Go server tests plus the page's sync-engine tests (needs Node 20+).
test:
	go vet ./...
	go test ./...
	node --test test/pad.test.js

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

install: build
	install -m 0755 bin/lanpad $(PREFIX)/bin/lanpad

clean:
	rm -rf bin dist
