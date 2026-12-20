#!/bin/sh
# Creates a self-signed code-signing identity "Thumbspan Dev" in the login keychain, used only
# to sign Thumbspan. With a stable identity, macOS keeps the Accessibility and Input Monitoring
# grants across rebuilds (ad-hoc signatures change with every build, which silently voids them).
#
# Safe to re-run: does nothing if the identity already exists.
# Remove later with: security delete-identity -c "Thumbspan Dev"
set -eu
NAME="Thumbspan Dev"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

# A usable identity means certificate plus private key; a lone certificate (half-finished
# import) needs deleting first: security delete-certificate -c "Thumbspan Dev"
if security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | awk -F'"' -v n="$NAME" '$2 == n { found = 1 } END { exit !found }'; then
    echo "\"$NAME\" already exists in the login keychain"
    exit 0
fi

# macOS's own LibreSSL: Homebrew's OpenSSL 3+/4 writes PKCS#12 files the keychain can't import.
OPENSSL=/usr/bin/openssl

WORK=$(mktemp -d "${TMPDIR:-/private/var/tmp}/thumbspan-cert.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -config "$WORK/cert.cnf" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null

# A throwaway password just for the transfer file; it never leaves this temp directory.
PASS=$("$OPENSSL" rand -hex 16)
"$OPENSSL" pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$NAME" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
    -out "$WORK/identity.p12" -passout "pass:$PASS" 2>/dev/null

# -T lets codesign use the private key without a prompt each time; -x makes it non-exportable.
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASS" -x -T /usr/bin/codesign >/dev/null
echo "created \"$NAME\" in the login keychain"
