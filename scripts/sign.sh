#!/bin/sh
# sign.sh <app> <identifier>: signs with the "Thumbspan Dev" identity when it exists
# (scripts/make-signing-cert.sh), so macOS keeps the permissions across rebuilds; ad-hoc
# otherwise. Looks for a usable identity (certificate plus private key), not just the
# certificate, and signs by its hash so a similarly named certificate can't make the name
# ambiguous. No -v: that hides self-signed identities, which codesign can still use.
set -eu
APP=$1
ID=$2
HASH=$(security find-identity -p codesigning "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null \
    | awk -F'"' '$2 == "Thumbspan Dev" { split($1, a, " "); print a[2]; exit }')
if [ -n "$HASH" ]; then
    codesign --force --sign "$HASH" --identifier "$ID" "$APP"
    echo "built $APP (signed: Thumbspan Dev)"
else
    codesign --force --sign - --identifier "$ID" "$APP"
    echo "built $APP (ad-hoc signed: permissions reset on every rebuild; see scripts/make-signing-cert.sh)"
fi
