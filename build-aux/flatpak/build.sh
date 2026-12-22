#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
app=net.armatik.Kitsune
if [[ $PROFILE == development ]]; then app+=.Devel; fi
manifest=build-aux/flatpak/.ci-flatpak-manifest.json
trap 'rm -f "$manifest"' EXIT
python3 - "$app" "$VERSION" "$manifest" <<'PY'
import json
from pathlib import Path
import sys

app, version, output = sys.argv[1:]
manifest = json.loads(Path(f'build-aux/flatpak/{app}.json').read_text())
module = next(m for m in manifest['modules'] if m['name'] == 'kitsune')
module.setdefault('post-install', []).extend([
    f'test "$(/app/bin/kitsune --version)" = "{version}"',
    'test -f /app/share/locale/ru/LC_MESSAGES/kitsune.mo',
    f'test -f /app/share/applications/{app}.desktop',
    f'test -f /app/share/metainfo/{app}.metainfo.xml',
    f'test -f /app/share/glib-2.0/schemas/{app}.gschema.xml',
])
Path(output).write_text(json.dumps(manifest))
PY
builder=(flatpak-builder)
if ! command -v flatpak-builder >/dev/null; then
    builder=(flatpak run --command=flatpak-builder org.flatpak.Builder)
fi
"${builder[@]}" --force-clean --disable-rofiles-fuse --state-dir=.flatpak-builder \
    --default-branch="$CHANNEL" --repo=repo builddir "$manifest"
mkdir -p release-assets
runtime=https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak build-bundle --runtime-repo="$runtime" repo "release-assets/$BUNDLE.flatpak" "$app" "$CHANNEL"
flatpak build-bundle --oci --runtime-repo="$runtime" repo "$BUNDLE.oci" "$app" "$CHANNEL"
tar -C "$BUNDLE.oci" -cf "release-assets/$BUNDLE.oci.tar" oci-layout index.json blobs
test -s "release-assets/$BUNDLE.flatpak"
