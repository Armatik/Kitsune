#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
# gnome.mkenums uses the absolute path from the host GLib pkg-config file.
mv /usr/bin/glib-mkenums /usr/bin/glib-mkenums.host && \
    printf '%s\n' '#!/bin/sh' 'parser=/work/project/.pixiewood/bin-aarch64/subprojects/glib/gobject/glib-mkenums' \
    'if test -x "$parser"; then exec "$parser" "$@"; fi' 'exec /usr/bin/glib-mkenums.host "$@"' > /usr/bin/glib-mkenums && \
    chmod +x /usr/bin/glib-mkenums
