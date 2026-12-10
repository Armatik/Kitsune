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

width=${geometry%x*}
height=${geometry#*x}
case "$geometry" in
    *x*) ;;
    *) echo "Invalid geometry '$geometry' (expected WIDTHxHEIGHT)" >&2; exit 2 ;;
esac
case "$width$height" in
    ''|*[!0-9]*) echo "Invalid geometry '$geometry' (expected WIDTHxHEIGHT)" >&2; exit 2 ;;
esac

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

# Xwayland can initialize its emulated output and root window to the host
# compositor's monitor size (observed: 1440x900 laptop panel) instead of the
# requested -geometry, and in that state the requested mode may be absent
# from the output's mode list. GTK then clamps test windows to that smaller
# monitor, shifting viewport-derived pagination limits (vala_catalog_view
# needs the full 1152x1000 window). Force the requested geometry on every
# connected output and verify the screen actually reports it; never run
# viewport-sensitive tests under a wrong screen.

xw() {
    DISPLAY="$display" GDK_BACKEND=x11 "$@"
}

screen_dimensions() {
    xw xdpyinfo 2>/dev/null | awk '/dimensions:/ {print $2; exit}'
}

geometry_settled() {
    attempt=0
    while [ "$attempt" -lt 10 ]; do
        if [ "$(screen_dimensions)" = "$geometry" ]; then
            return 0
        fi
        attempt=$((attempt + 1))
        sleep 0.1
    done
    return 1
}

connected_outputs() {
    xw xrandr 2>/dev/null | awk '/ connected/ {print $1}'
}

# Synthesize the requested mode with cvt/gtf and attach it to the output.
# The new mode is named exactly WIDTHxHEIGHT so --mode "$geometry" matches.
add_geometry_mode() {
    target=$1
    modeline=''
    if command -v cvt >/dev/null 2>&1; then
        modeline=$(cvt "$width" "$height" 60 2>/dev/null \
            | awk '/Modeline/ {sub(/^[ \t]*Modeline[ \t]+"[^"]*"[ \t]*/, ""); print; exit}')
    fi
    if [ -z "$modeline" ] && command -v gtf >/dev/null 2>&1; then
        modeline=$(gtf "$width" "$height" 60 2>/dev/null \
            | awk '/Modeline/ {sub(/^[ \t]*Modeline[ \t]+"[^"]*"[ \t]*/, ""); print; exit}')
    fi
    if [ -z "$modeline" ]; then
        return 1
    fi
    # Intentional word splitting: modeline is a list of numeric parameters.
    xw xrandr --newmode "$geometry" $modeline >/dev/null 2>&1 || true
    xw xrandr --addmode "$target" "$geometry" >/dev/null 2>&1 || true
    xw xrandr --output "$target" --mode "$geometry" >/dev/null 2>&1
}

if command -v xrandr >/dev/null 2>&1; then
    for output in $(connected_outputs); do
        xw xrandr --output "$output" --mode "$geometry" >/dev/null 2>&1 || true
    done
fi

if ! geometry_settled; then
    if command -v xrandr >/dev/null 2>&1; then
        for output in $(connected_outputs); do
            add_geometry_mode "$output" || true
        done
    fi
fi

if ! geometry_settled; then
    if command -v xrandr >/dev/null 2>&1; then
        xw xrandr -s "$geometry" >/dev/null 2>&1 || true
    fi
fi

if ! geometry_settled; then
    echo "run-xwayland: cannot set $display to $geometry (screen reports: $(screen_dimensions))." >&2
    echo "Requested mode may be missing from the output mode list and all fallbacks failed." >&2
    if command -v xrandr >/dev/null 2>&1; then
        echo "Current RandR state:" >&2
        xw xrandr >&2 || true
    else
        echo "xrandr is not installed; cannot force the requested geometry." >&2
    fi
    echo "Xwayland log: $log" >&2
    exit 1
fi

# The GL renderer's DRI3 swap buffers can block the GTK main loop ~1s per
# frame under host Xwayland; force the software renderer for deterministic timing.
DISPLAY="$display" GDK_BACKEND=x11 GSK_RENDERER=cairo "$@"