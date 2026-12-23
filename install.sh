#!/bin/sh
# Installs the latest LANning Pad release.
#   macOS: LANning Pad.app in /Applications plus the lanpad command.
#   Linux: the lanpad command.
#
#   curl -fsSL https://raw.githubusercontent.com/chrstphr84/LANning-Pad/main/install.sh | sh
#   curl -fsSL .../install.sh | sh -s -- --cli-only     (or --app-only)
#
# LANPAD_BIN_DIR installs the command somewhere other than /usr/local/bin;
# LANPAD_APP_DIR, the app somewhere other than /Applications.
# Plain ASCII only: without a UTF-8 locale, sh can read a non-ASCII byte after $VAR as part of its name.
set -eu

REPO="chrstphr84/LANning-Pad"
BASE="https://github.com/$REPO/releases/latest/download"
APP_NAME="LANning Pad"
was_running=0
BIN_DIR="${LANPAD_BIN_DIR:-/usr/local/bin}"

want_app=1
want_cli=1
for arg in "$@"; do
	case "$arg" in
		--app-only) want_cli=0 ;;
		--cli-only) want_app=0 ;;
		-h|--help)
			echo "Usage: install.sh [--app-only | --cli-only]"
			echo "Installs the latest LANning Pad: the app (macOS) and the lanpad command in \$LANPAD_BIN_DIR (default /usr/local/bin)."
			exit 0 ;;
		*) echo "Unknown option: $arg" >&2; exit 2 ;;
	esac
done

say() { printf '%s\n' "$*"; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

os=$(uname -s)
arch=$(uname -m)
case "$os" in
	Darwin) cli_asset="lanpad-macos" ;;
	Linux)
		want_app=0
		case "$arch" in
			x86_64|amd64) cli_asset="lanpad-linux-amd64" ;;
			aarch64|arm64) cli_asset="lanpad-linux-arm64" ;;
			*) fail "no Linux build for $arch." ;;
		esac ;;
	*) fail "this installer is for macOS and Linux. On Windows, download lanpad-windows-amd64.exe from https://github.com/$REPO/releases/latest" ;;
esac
[ "$want_app" = 1 ] || [ "$want_cli" = 1 ] || fail "nothing to install."
command -v curl >/dev/null || fail "curl is required."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fetch() { curl -fL --retry 2 --progress-bar -o "$tmp/$1" "$BASE/$1" || fail "couldn't download $1."; }

# Every release since 0.16.0 carries SHA256SUMS; without it, nothing is installed.
curl -fsSL -o "$tmp/SHA256SUMS" "$BASE/SHA256SUMS" ||
	fail "couldn't download SHA256SUMS, so the download can't be checked. Nothing was installed."
verify() {
	expected=$(awk -v f="$1" '$2 == f || $2 == "*" f { print $1 }' "$tmp/SHA256SUMS")
	[ -n "$expected" ] || fail "$1 is missing from SHA256SUMS."
	if command -v shasum >/dev/null; then actual=$(shasum -a 256 "$tmp/$1" | awk '{print $1}')
	else actual=$(sha256sum "$tmp/$1" | awk '{print $1}'); fi
	[ "$expected" = "$actual" ] || fail "$1 doesn't match its checksum. Nothing was installed."
}

if [ "$want_app" = 1 ]; then
	say "Downloading ${APP_NAME}..."
	fetch LANning-Pad.zip
	verify LANning-Pad.zip
fi
if [ "$want_cli" = 1 ]; then
	say "Downloading lanpad..."
	fetch "$cli_asset"
	verify "$cli_asset"
fi

if [ "$want_app" = 1 ]; then
	ditto -x -k "$tmp/LANning-Pad.zip" "$tmp/app"
	[ -d "$tmp/app/${APP_NAME}.app" ] || fail "the download didn't contain ${APP_NAME}.app."
	dest="${LANPAD_APP_DIR:-/Applications}"
	[ -w "$dest" ] || { dest="$HOME/Applications"; mkdir -p "$dest"; }
	# Only a copy running from the folder being replaced is quit.
	exe="$dest/${APP_NAME}.app/Contents/MacOS/LANningPad"
	if pgrep -fxq "$exe"; then
		was_running=1
		say "Quitting ${APP_NAME}..."
		osascript -e "quit app \"$dest/${APP_NAME}.app\"" >/dev/null 2>&1 || true
		i=0; while pgrep -fxq "$exe" && [ $i -lt 20 ]; do sleep 0.5; i=$((i + 1)); done
		if pgrep -fxq "$exe"; then fail "quit ${APP_NAME}, then run this again."; fi
	fi
	rm -rf "$dest/${APP_NAME}.app"
	ditto "$tmp/app/${APP_NAME}.app" "$dest/${APP_NAME}.app"
	say "Installed $dest/${APP_NAME}.app"
	if [ "$was_running" = 1 ]; then open "$dest/${APP_NAME}.app"; fi
fi

if [ "$want_cli" = 1 ]; then
	if [ -d "$BIN_DIR" ] && [ -w "$BIN_DIR" ]; then
		install -m 0755 "$tmp/$cli_asset" "$BIN_DIR/lanpad"
	else
		say "Installing lanpad in $BIN_DIR needs an administrator password."
		sudo mkdir -p "$BIN_DIR"
		sudo install -m 0755 "$tmp/$cli_asset" "$BIN_DIR/lanpad"
	fi
	say "Installed $BIN_DIR/lanpad ($("$BIN_DIR/lanpad" -version 2>/dev/null || echo lanpad))"
fi

if [ "$want_app" = 1 ] && [ "$was_running" = 0 ]; then
	say ""
	say "Open ${APP_NAME} from Applications. The first time sharing starts, macOS asks"
	say "whether lanpad may accept incoming connections: click Allow."
fi
