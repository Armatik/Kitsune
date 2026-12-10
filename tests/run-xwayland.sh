#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

set -eu

if [ "$#" -eq 0 ]; then
    echo "Usage: $0 command [argument ...]" >&2
    exit 2
fi

display="${KITSUNE_XWAYLAND_DISPLAY:-:91}"
geometry="${KITSUNE_XWAYLAND_GEOMETRY:-1920x1080}"
log="${TMPDIR:-/tmp}/kitsune-xwayland${display}.log"

Xwayland "$display" -geometry "$geometry" -noreset -ac >"$log" 2>&1 &
xwayland_pid=$!
trap 'kill "$xwayland_pid" 2>/dev/null || true; wait "$xwayland_pid" 2>/dev/null || true' EXIT HUP INT TERM

attempt=0
until DISPLAY="$display" GDK_BACKEND=x11 xdpyinfo >/dev/null 2>&1; do
    attempt=$((attempt + 1))
    if [ "$attempt" -ge 50 ] || ! kill -0 "$xwayland_pid" 2>/dev/null; then
        echo "Xwayland failed to start; see $log" >&2
        exit 1
    fi
    sleep 0.1
done

# The GL renderer's DRI3 swap buffers can block the GTK main loop ~1s per
# frame under host Xwayland; force the software renderer for deterministic timing.
DISPLAY="$display" GDK_BACKEND=x11 GSK_RENDERER=cairo "$@"
