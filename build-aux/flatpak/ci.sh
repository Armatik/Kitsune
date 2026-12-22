#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

# Keep Bubblewrap's build and icon validation in unprivileged user namespaces.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/src" "$tmp/home"
# Use the runner clock even if the commit timestamp is ahead of it.
git archive HEAD | tar -xmf - -C "$tmp/src"
chown -R nobody:nobody "$tmp"
(
    cd "$tmp/src"
    runuser -u nobody -- env HOME="$tmp/home" bash build-aux/flatpak/build.sh
)
mkdir -p release-assets
cp "$tmp/src/release-assets/$BUNDLE".{flatpak,oci.tar} release-assets/
