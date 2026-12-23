#!/bin/sh
# Publishes the GitHub release for the current version: the tag must already be pushed.
# Notes come from that version's CHANGELOG.md section.
set -eu
cd "$(dirname "$0")/.."
VERSION=$(tr -d '[:space:]' < VERSION)
TAG="v$VERSION"
# The app checks an update's code signature, so a release must come from the signing identity.
codesign -dvv "dist/LANning Pad.app" 2>&1 | grep -q "Authority=LANning Pad Local Signing" ||
	{ echo "dist/LANning Pad.app isn't signed with LANning Pad Local Signing; installed copies would refuse it." >&2; exit 1; }
git ls-remote --exit-code --tags origin "refs/tags/$TAG" >/dev/null || { echo "Push $TAG first." >&2; exit 1; }

NOTES=$(mktemp)
trap 'rm -f "$NOTES"' EXIT
awk -v v="$VERSION" '
	$0 ~ "^## \\[" v "\\]" { on = 1; next }
	on && /^## \[/ { exit }
	on { print }
' CHANGELOG.md > "$NOTES"

gh release create "$TAG" --title "LANning Pad $VERSION" --notes-file "$NOTES" --verify-tag \
	dist/LANning-Pad.zip \
	dist/lanpad-macos \
	dist/lanpad-linux-amd64 \
	dist/lanpad-linux-arm64 \
	dist/lanpad-windows-amd64.exe \
	dist/SHA256SUMS \
	dist/SHA256SUMS.sig
