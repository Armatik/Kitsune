#!/usr/bin/env bash
# Reproducible local Flatpak build + isolated smoke test for the native
# Vala package gate (phase 8, B7/S16).
#
#   ./scripts/flatpak-build-smoke.sh
#
# Builds build-aux/flatpak/net.armatik.Kitsune.json into a throwaway repo,
# installs net.armatik.Kitsune there, and runs `kitsune --version`
# from the isolated install. No real profile data and no network calls are
# required beyond the initial runtime fetch.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MANIFEST="$REPO_ROOT/build-aux/flatpak/net.armatik.Kitsune.json"
WORKDIR="$REPO_ROOT/.flatpak-native-build/smoke.$$"
REPO="$WORKDIR/repo"
BUILD="$WORKDIR/build"
STATE="$WORKDIR/state"
INSTALLED_BY_US=0

cleanup() {
  if [ "$INSTALLED_BY_US" -eq 1 ]; then
    flatpak --user uninstall -y net.armatik.Kitsune >/dev/null 2>&1 || true
  fi
  rm -rf "$WORKDIR"
}

# Preflight: abort before touching anything if the stable app is already
# installed, so cleanup can never uninstall a pre-existing installation.
if flatpak info net.armatik.Kitsune >/dev/null 2>&1; then
  echo "net.armatik.Kitsune is already installed; aborting to avoid a destructive collision with the stable install" >&2
  exit 1
fi

trap cleanup EXIT

command -v flatpak >/dev/null || { echo "flatpak not found" >&2; exit 1; }

builder=(flatpak-builder)
if ! command -v flatpak-builder >/dev/null; then
  flatpak info org.flatpak.Builder >/dev/null 2>&1 || {
    echo "flatpak-builder not found and org.flatpak.Builder is not installed" >&2
    exit 1
  }
  builder=(flatpak run --command=flatpak-builder org.flatpak.Builder)
fi

mkdir -p "$REPO" "$STATE"

"${builder[@]}" --state-dir="$STATE" --disable-rofiles-fuse \
  --repo="$REPO" --install-deps-from=flathub \
  "$BUILD" "$MANIFEST"

REF="$WORKDIR/kitsune.flatpakref"
printf '[Flatpak Ref]\nName=net.armatik.Kitsune\nBranch=master\nUrl=file://%s\nIsRuntime=false\n' "$REPO" > "$REF"
flatpak --user --noninteractive --from install "$REF"
INSTALLED_BY_US=1

# --version exits before Adw.init()/GApplication startup, so this proves the
# packaged native binary and its resources load without touching the real
# profile or the network.
out="$(flatpak run net.armatik.Kitsune --version)"
[ "$out" = "1.0.0" ] || { echo "unexpected version output: $out" >&2; exit 1; }

# With "separate-locales": false the Russian catalog ships inside the app
# itself instead of a separate .Locale branch that build-bundle would drop.
flatpak run --command=sh net.armatik.Kitsune -c \
  'test -f /app/share/locale/ru/LC_MESSAGES/kitsune.mo' \
  || { echo "installed package lacks Russian share/locale/ru/LC_MESSAGES/kitsune.mo" >&2; exit 1; }

echo "flatpak smoke OK"
