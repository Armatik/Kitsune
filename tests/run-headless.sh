#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

set -eu

if [ "$#" -eq 0 ]; then
    echo "Usage: $0 command [argument ...]" >&2
    exit 2
fi

geometry="${KITSUNE_HEADLESS_GEOMETRY:-1920x1080}"
case "$geometry" in
    *x*) ;;
    *) echo "Invalid geometry '$geometry' (expected WIDTHxHEIGHT)" >&2; exit 2 ;;
esac

socket="${KITSUNE_HEADLESS_DISPLAY:-kitsune-headless-$$}"
log="${TMPDIR:-/tmp}/kitsune-headless-$$.log"
runtime_dir="${XDG_RUNTIME_DIR:?XDG_RUNTIME_DIR must be set}"

mutter --headless --wayland --no-x11 \
    --wayland-display="$socket" --virtual-monitor "$geometry" \
    >"$log" 2>&1 &
compositor_pid=$!
trap 'kill "$compositor_pid" 2>/dev/null || true; wait "$compositor_pid" 2>/dev/null || true' EXIT HUP INT TERM

attempt=0
until [ -S "$runtime_dir/$socket" ]; do
    attempt=$((attempt + 1))
    if [ "$attempt" -ge 50 ] || ! kill -0 "$compositor_pid" 2>/dev/null; then
        echo "Headless Mutter failed to start; see $log" >&2
        exit 1
    fi
    sleep 0.1
done

env -u DISPLAY WAYLAND_DISPLAY="$runtime_dir/$socket" GDK_BACKEND=wayland GSK_RENDERER=cairo "$@"
