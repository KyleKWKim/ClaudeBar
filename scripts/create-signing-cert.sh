#!/bin/bash
# One-time: create a self-signed code signing certificate, "ClaudeBar Local
# Signing", in the login keychain. Local builds signed with it keep the same
# identity, so the Keychain's "Always Allow" for ClaudeBar survives rebuilds.
#
# The certificate stays in your keychain and is only usable on this Mac. It is
# not trusted system-wide and doesn't need to be.
set -euo pipefail

NAME="ClaudeBar Local Signing"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then
    echo "\"$NAME\" already exists."
    exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<CNF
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

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null
PASS=$(openssl rand -hex 16)
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
    -out "$TMP/id.p12" -passout "pass:$PASS"
# -T lets codesign use the key without a prompt.
security import "$TMP/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
    -P "$PASS" -T /usr/bin/codesign
echo "Created \"$NAME\"."
