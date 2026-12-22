#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Meson records inherited environment variables in its test logs. Start with
# a small, explicit environment before creating the test bus and displays.
set -eu

suite=${1:-}
if [ "$#" -gt 0 ]; then
    shift
fi

here=$(dirname "$0")
case "$suite" in
    headless)
        set -- dbus-run-session --config-file="$here/gui-session.conf" -- "$here/run-headless.sh" \
            meson test --no-suite x11 --no-suite rollback --print-errorlogs "$@"
        ;;
    rollback)
        set -- meson test --suite rollback --print-errorlogs "$@"
        ;;
    secrets)
        set -- "$here/run-isolated-secrets.sh" "$@"
        ;;
    x11)
        set -- dbus-run-session --config-file="$here/gui-session.conf" -- "$here/run-headless-x11.sh" \
            meson test --suite x11 --print-errorlogs "$@"
        ;;
    *)
        echo "Usage: $0 {headless|rollback|secrets|x11} -C BUILD_DIR [Meson test options]" >&2
        exit 2
        ;;
esac

exec env -i HOME="$HOME" PATH="$PATH" USER="${USER:-$(id -un)}" \
    LANG=C.UTF-8 XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-}" GTK_A11Y=none \
    ALSOFT_DRIVERS=null PYTHONDONTWRITEBYTECODE=1 "$@"
