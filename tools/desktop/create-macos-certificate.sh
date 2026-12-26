#!/usr/bin/env bash
# Run once per publisher. Never generate a new identity for each release.
set -euo pipefail
umask 077
out=${1:-"$HOME/.config/sm-remote/macos-signing"}
mkdir -p "$(dirname "$out")"
if ! mkdir "$out"; then
    echo 'Choose a new directory. Existing signing material will not be replaced.' >&2
    exit 1
fi
cd "$out"
trap 'rm -f key.pem password signing.p12 github.env.tmp' EXIT
openssl rand -hex 32 > password
openssl req -new -x509 -newkey rsa:3072 -sha256 -days 7305 -batch \
    -passout file:password -keyout key.pem -out certificate.pem -config /dev/stdin <<'EOF'
[req]
prompt = no
distinguished_name = subject
x509_extensions = signing
[subject]
CN = SM Remote Code Signing
[signing]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF
# macOS security import needs the older PKCS#12 transport format with OpenSSL 3.
openssl pkcs12 -export -in certificate.pem -inkey key.pem -out signing.p12 \
    -passin file:password -passout stdin -name 'SM Remote Code Signing' \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 < password
{
    printf 'MACOS_CERTIFICATE_P12_BASE64='
    openssl base64 -A -in signing.p12
    printf '\nMACOS_CERTIFICATE_PASSWORD='
    cat password
} > github.env.tmp
mv github.env.tmp github.env
# codesign identifies certificates by their SHA-1 fingerprint, not the CN.
identity=$(openssl x509 -in certificate.pem -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':')
printf 'MACOS_SELF_SIGN_IDENTITY=%s\nGitHub secrets file: %s/github.env\n' "$identity" "$PWD"
