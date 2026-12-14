#!/bin/sh
# Builds dist/LANning Pad.app: the SwiftUI companion with the lanpad server bundled inside.
set -eu
cd "$(dirname "$0")/.."

VERSION=$(tr -d '[:space:]' < VERSION)
APP="dist/LANning Pad.app"
ARCHS="--arch arm64 --arch x86_64"

make mac
swift build -c release --package-path macos $ARCHS
BIN="$(swift build -c release --package-path macos $ARCHS --show-bin-path)/LANningPad"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/LANningPad"
cp dist/lanpad-macos "$APP/Contents/MacOS/lanpad"
sed "s/__VERSION__/$VERSION/g" macos/Info.plist > "$APP/Contents/Info.plist"

# App icon from the project image, rounded to the macOS icon shape.
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
swift macos/make-icon.swift "LANning Pad.jpeg" "$WORK/icon.png"
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
	sips -z $s $s "$WORK/icon.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
	sips -z $((s * 2)) $((s * 2)) "$WORK/icon.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Sign the inner executable first, then the bundle. With a stable identity (see
# macos/make-signing-cert.sh), macOS keeps permissions such as Input Monitoring across
# updates; an ad-hoc signature changes with every build, so they have to be granted again.
IDENTITY=${LANPAD_SIGN_IDENTITY:-}
if [ -z "$IDENTITY" ] && security find-identity -p codesigning 2>/dev/null | grep -q '"LANning Pad Local Signing"'; then
	IDENTITY="LANning Pad Local Signing"
fi
sign() {
	codesign --force --sign "$1" "$APP/Contents/MacOS/lanpad" && codesign --force --sign "$1" "$APP"
}
SIGNED_WITH=ad-hoc
if [ -n "$IDENTITY" ] && [ "$IDENTITY" != "-" ]; then
	# errSecInternalComponent here usually means macOS wanted to ask before codesign could
	# use the key and couldn't show the prompt (e.g. an SSH or agent shell). See
	# docs/SIGNING-SETUP.md. Fall back to ad-hoc so the build still finishes.
	if sign "$IDENTITY"; then
		SIGNED_WITH=$IDENTITY
	else
		echo "warning: couldn't sign with \"$IDENTITY\"; signing ad-hoc instead (see docs/SIGNING-SETUP.md)" >&2
		sign -
	fi
else
	sign -
fi
codesign --verify --deep --strict "$APP"
echo "Built $APP ($VERSION, signed $SIGNED_WITH)"
