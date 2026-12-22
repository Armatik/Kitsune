#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Run XTest smoke tests without exposing windows or input to the desktop.
# For podman exec, forward DISPLAY, XAUTHORITY, GDK_BACKEND and GSK_RENDERER.

set -euo pipefail

if (( $# == 0 )); then
    echo "Usage: $0 command [argument ...]" >&2
    exit 2
fi

export KITSUNE_HEADLESS_GEOMETRY="${KITSUNE_HEADLESS_GEOMETRY:-1920x1080}"
if ! [[ "$KITSUNE_HEADLESS_GEOMETRY" =~ ^[1-9][0-9]*x[1-9][0-9]*$ ]]; then
    echo "Expected WIDTHxHEIGHT for KITSUNE_HEADLESS_GEOMETRY" >&2
    exit 2
fi

unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET XAUTHORITY KITSUNE_HEADLESS_DISPLAY
if command -v xvfb-run >/dev/null && command -v Xvfb >/dev/null; then
    exec xvfb-run -a -s "-screen 0 ${KITSUNE_HEADLESS_GEOMETRY}x24 -nolisten tcp" \
        env GDK_BACKEND=x11 GSK_RENDERER=cairo "$@"
fi

# Start Xwayland only inside the private Mutter session. The server chooses a
# free display and reports its number through -displayfd when ready.
exec "$(dirname "$0")/run-headless.sh" bash -c '
    set -euo pipefail
    XAUTHORITY=$(mktemp)
    export XAUTHORITY
    pid=
    cleanup() {
        if [[ -n ${pid:-} ]]; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        fi
        rm -f "$XAUTHORITY"
    }
    trap cleanup EXIT
    cookie=$(mcookie)
    # Xwayland reads the initial cookie before it announces the display.
    printf "add :0 . %s\n" "$cookie" | xauth -q
    coproc SERVER {
        exec Xwayland -displayfd 1 -geometry "$KITSUNE_HEADLESS_GEOMETRY" \
            -nolisten tcp -auth "$XAUTHORITY" -noreset -shm
    }
    pid=$SERVER_PID
    if ! read -r -t 10 number <&"${SERVER[0]}" || ! [[ "$number" =~ ^[0-9]+$ ]]; then
        echo "Headless Xwayland failed to start" >&2
        exit 1
    fi
    export DISPLAY=:$number GDK_BACKEND=x11 GSK_RENDERER=cairo
    unset WAYLAND_DISPLAY
    printf "add %s . %s\n" "$DISPLAY" "$cookie" | xauth -q
    unset cookie
    "$@"
' run-headless-x11 "$@"
