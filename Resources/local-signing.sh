#!/bin/bash
set -euo pipefail

# Create a local signing identity once, without granting it system trust.
name="Kiri Local Development (io.github.magicismight.Kiri)"
keychain="$HOME/Library/Keychains/login.keychain-db"
if [[ ! -f "$keychain" ]]; then
    echo "No login keychain. Set KIRI_SIGN_IDENTITY to a code signing identity." >&2
    exit 1
fi
create_identity() (
    umask 077
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/kiri-sign.XXXXXXXX")
    trap 'rm -f "$tmp/private.pem" "$tmp/cert.pem" "$tmp/local.p12" "$tmp/config"; rmdir "$tmp"' EXIT
    cat >"$tmp/config" <<CONFIG
[req]
distinguished_name = dn
prompt = no
x509_extensions = usage
[dn]
CN = $name
[usage]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONFIG
    /usr/bin/openssl req -new -newkey rsa:3072 -x509 -sha256 -days 3650 -nodes \
        -config "$tmp/config" -keyout "$tmp/private.pem" -out "$tmp/cert.pem"
    wrap=$(/usr/bin/openssl rand -hex 24)
    /usr/bin/openssl pkcs12 -export -inkey "$tmp/private.pem" -in "$tmp/cert.pem" \
        -name "$name" -passout fd:3 -out "$tmp/local.p12" 3<<<"$wrap"
    /usr/bin/security import "$tmp/local.p12" -k "$keychain" -P "$wrap" -x -T /usr/bin/codesign
)

if ! /usr/bin/security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
    create_identity
fi
/usr/bin/codesign --force --timestamp=none --keychain "$keychain" --sign "$name" .build/Kiri.app
