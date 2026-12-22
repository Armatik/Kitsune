#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
: "${KEYSTORE_BASE64:?Missing Android signing keystore}"
: "${KEYSTORE_PASSWORD:?Missing Android keystore password}"
umask 077
key=$(mktemp)
trap 'rm -f "$key"' EXIT
printf '%s' "$KEYSTORE_BASE64" | base64 -d > "$key"
unset KEYSTORE_BASE64
apksigner sign --ks "$key" --ks-pass env:KEYSTORE_PASSWORD --v4-signing-enabled false \
    --out "$2" "$1"
apksigner verify --verbose --print-certs "$2"
chmod 644 "$2"
