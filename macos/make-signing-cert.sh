#!/bin/sh
# Creates a self-signed code-signing identity, "LANning Pad Local Signing", in your login
# keychain. build-app.sh uses it when present. Every build signed with it has the same
# identity, so macOS keeps Input Monitoring and other permissions across updates.
# It only works on this Mac: nobody else trusts it, and Gatekeeper still treats the app
# as from an unidentified developer when it's copied elsewhere.
set -eu
NAME="LANning Pad Local Signing"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then
	echo "\"$NAME\" already exists."
	exit 0
fi
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
# macOS's own LibreSSL writes a .p12 that the keychain can import.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$WORK/cert.cnf" \
	-keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
PASS=$(/usr/bin/openssl rand -hex 16)
/usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$NAME" \
	-out "$WORK/id.p12" -passout "pass:$PASS"
security import "$WORK/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" -T /usr/bin/codesign
# Without Apple's tools in the key's partition list, codesign fails with
# errSecInternalComponent and the keychain dialog reappears however often it's approved.
PARTITION_CMD="security set-key-partition-list -S apple-tool:,apple:,codesign: -s -t private -l \"$NAME\" \"$HOME/Library/Keychains/login.keychain-db\""
if [ -t 0 ]; then
	echo "Letting codesign use the key. Enter your login keychain password:"
	security set-key-partition-list -S apple-tool:,apple:,codesign: -s -t private -l "$NAME" \
		"$HOME/Library/Keychains/login.keychain-db" >/dev/null
else
	echo "Not run in a terminal, so codesign can't use the key yet. Run this yourself:"
	echo "  $PARTITION_CMD"
fi
echo "Created \"$NAME\". Rebuild with make app; the next build is signed with it."
echo "Permissions granted to that build carry over to later builds signed the same way."
