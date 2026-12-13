#!/usr/bin/env bash
# Reproducible local Flatpak build + isolated smoke test for the native
# Vala package gate (phase 8, B7/S16).
#
#   ./scripts/flatpak-build-smoke.sh
#
# Builds build-aux/flatpak/net.armatik.Kitsune.json into a throwaway repo,
# installs net.armatik.Kitsune there, and runs `kitsune-vala --version`
# from the isolated install. No real profile data and no network calls are
# required beyond the initial runtime fetch.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MANIFEST="$REPO_ROOT/build-aux/flatpak/net.armatik.Kitsune.json"
WORKDIR="${TMPDIR:-/tmp}/kitsune-flatpak-smoke.$$"
REPO="$WORKDIR/repo"
BUILD="$WORKDIR/build"

cleanup() {
  flatpak --user uninstall -y net.armatik.Kitsune >/dev/null 2>&1 || true
  rm -rf "$WORKDIR"
}
trap cleanup EXIT

command -v flatpak >/dev/null || { echo "flatpak not found" >&2; exit 1; }
command -v flatpak-builder >/dev/null || { echo "flatpak-builder not found" >&2; exit 1; }

mkdir -p "$REPO"
flatpak --user remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo || true

flatpak-builder --repo="$REPO" --install-deps-from=flathub \
  "$BUILD" "$MANIFEST"

flatpak --user --install-deps-from=flathub \
  --repo="$REPO" --non-interactive install net.armatik.Kitsune

# --version exits before Adw.init()/GApplication startup, so this proves the
# packaged native binary and its resources load without touching the real
# profile or the network.
out="$(flatpak run --non-interactive net.armatik.Kitsune --version)"
[ "$out" = "1.0.0" ] || { echo "unexpected version output: $out" >&2; exit 1; }

echo "flatpak smoke OK"