#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Manual real-Mutter acceptance for Kitsune.DisplayRotator.
# Runs the test executable inside an isolated headless gnome-shell session:
# dbus-run-session + official gnome-shell --headless with a virtual 1280x720
# monitor, unique WAYLAND_DISPLAY, temporary HOME/XDG dirs and an in-memory
# GSettings backend. Never touches the physical display or the user profile.
set -u

here="$(cd "$(dirname "$0")" && pwd)"
build_dir="${1:?usage: run-real-display-rotate.sh <build-dir>}"
repo="$here/.."
exe="$build_dir/tests/vala/platform/vala-real-display-rotate-tests"

if [ ! -x "$exe" ]; then
    echo "real-mutter: executable not found: $exe (build first)" >&2
    exit 1
fi
for prog in dbus-run-session gnome-shell; do
    command -v "$prog" >/dev/null 2>&1 || {
        echo "real-mutter: required program missing: $prog" >&2
        exit 1
    }
done

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home" "$tmp/xdg-data" "$tmp/xdg-cache" "$tmp/xdg-runtime" "$tmp/xdg-config"

export HOME="$tmp/home"
export XDG_DATA_DIRS="$tmp/xdg-data${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}:/usr/share"
export XDG_CACHE_HOME="$tmp/xdg-cache"
export XDG_RUNTIME_DIR="$tmp/xdg-runtime"
export XDG_CONFIG_HOME="$tmp/xdg-config"
export GSETTINGS_BACKEND=memory
export LC_ALL=C
export LANGUAGE=C
export WAYLAND_DISPLAY="wayland-real-mutter-$$"
export KITSUNE_REAL_MUTTER_FIXTURE="$repo/fixtures/ui/real-mutter-get-current-state.txt"

dbus-run-session -- env HOME="$HOME" XDG_DATA_DIRS="$XDG_DATA_DIRS" XDG_CACHE_HOME="$XDG_CACHE_HOME" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" GSETTINGS_BACKEND="$GSETTINGS_BACKEND" LC_ALL="$LC_ALL" LANGUAGE="$LANGUAGE" WAYLAND_DISPLAY="$WAYLAND_DISPLAY" KITSUNE_REAL_MUTTER_FIXTURE="$KITSUNE_REAL_MUTTER_FIXTURE" KIT_EXE="$exe" bash -c '
    gnome-shell --no-x11 --wayland --headless \
        --virtual-monitor 1280x720 &
    shell_pid=$!
    for _ in $(seq 1 100); do
        [ -n "$(dbus-send --session --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.ListNames 2>/dev/null | grep org.gnome.Mutter.DisplayConfig)" ] && break
        sleep 0.1
    done
    "$KIT_EXE" --tap
    rc=$?
    kill "$shell_pid" 2>/dev/null
    wait "$shell_pid" 2>/dev/null
    exit "$rc"
'
rc=$?

if [ "$rc" -eq 0 ]; then
    echo "real-mutter: PASS"
else
    echo "real-mutter: FAIL (exit $rc)" >&2
fi
exit "$rc"