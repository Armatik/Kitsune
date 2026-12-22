#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Run the optional Python/libsecret round trip with a private login keyring.
set -euo pipefail

if [[ ${1:-} != -C || -z ${2:-} ]]; then
    echo "Usage: $0 -C BUILD_DIR [Meson test options]" >&2
    exit 2
fi

site=$(python3 -c 'import site; print(site.getusersitepackages())')
home=$(mktemp -d)
trap 'rm -rf -- "$home"' EXIT
mkdir -m 700 "$home"/{config,cache,data,state,run,control}

# Keep Python packages from the invoking environment available without
# inheriting a session bus address, keyring socket or desktop credentials.
env -i PATH="$PATH" HOME="$home" LANG=C.UTF-8 GIO_USE_VFS=local \
    XDG_CONFIG_HOME="$home/config" XDG_CACHE_HOME="$home/cache" \
    XDG_DATA_HOME="$home/data" XDG_STATE_HOME="$home/state" \
    XDG_RUNTIME_DIR="$home/run" GNOME_KEYRING_CONTROL="$home/control" \
    PYTHONPATH="$site" PYTHONDONTWRITEBYTECODE=1 \
    dbus-run-session -- bash -c '
        set -euo pipefail
        python3 -c "from keyring.backends.SecretService import Keyring"
        head -c 32 /dev/urandom | base64 | gnome-keyring-daemon \
            --foreground --unlock --components=secrets \
            --control-directory="$GNOME_KEYRING_CONTROL" >"$HOME/daemon.log" 2>&1 &
        daemon=$!
        cleanup() {
            kill "$daemon" 2>/dev/null || true
            wait "$daemon" 2>/dev/null || true
        }
        trap cleanup EXIT

        for attempt in {1..50}; do
            owner=$(gdbus call --session --dest org.freedesktop.DBus \
                --object-path /org/freedesktop/DBus \
                --method org.freedesktop.DBus.GetConnectionUnixProcessID \
                org.freedesktop.secrets 2>/dev/null || true)
            if [[ "$owner" == "(uint32 $daemon,)" ]] && kill -0 "$daemon" 2>/dev/null; then
                KITSUNE_SECRET_SERVICE_TEST=1 meson test --no-rebuild \
                    --logbase isolated-secrets --print-errorlogs "$@" vala_secret_service_live
                KITSUNE_SECRET_SERVICE_TEST=1 KITSUNE_TEST_FILE_BACKEND=1 \
                    meson test --no-rebuild --logbase isolated-secret-file \
                    --print-errorlogs "$@" vala_secret_service_live
                exit 0
            fi
            kill -0 "$daemon" 2>/dev/null || break
            sleep 0.1
        done
        echo "Private Secret Service could not be verified. No test issued." >&2
        exit 1
    ' run-isolated-secrets "$@"
