#!/usr/bin/env bash
# test-isolated.sh - Verify the native Kitsune.app runs without Homebrew.
# Launches the bundled kitsune-vala executable in a minimal environment and
# smoke-tests the DMG mount.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="dist/Kitsune.app"
DMG="${DMG_PATH:-}"
BREW="${HOMEBREW_PREFIX:-/opt/homebrew}"
APP_NAME="Kitsune"
APP_ID="net.armatik.Kitsune"
SMOKE_SECONDS="${SMOKE_SECONDS:-8}"

if [ ! -d "$APP" ]; then
    echo "ERROR: $APP not found. Run scripts/bundle-macos.sh first." >&2
    exit 1
fi

. scripts/macos-bundle-env.sh "$APP"

if [ -z "$DMG" ]; then
    DMG="$(find dist -maxdepth 1 -name 'Kitsune-*.dmg' -type f -print 2>/dev/null \
        | sort | tail -1)"
fi

echo "==> Kitsune isolation test"
echo "    App:  $APP"
echo "    DMG:  ${DMG:-missing}"
echo "    Brew: $BREW"

indent() {
    while IFS= read -r line; do
        echo "    $line"
    done
}

fail_with_log() {
    local message="$1"
    local log_file="${2:-}"
    echo ""
    echo "FAIL: $message"
    if [ -n "$log_file" ] && [ -f "$log_file" ]; then
        echo "---- log: $log_file ----"
        sed -n '1,220p' "$log_file" | indent
        echo "---- end log ----"
    fi
    exit 1
}

cleanup_pid() {
    local pid="${1:-}"
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null && return 0 || true
        for _ in 1 2 3 4 5; do
            kill -0 "$pid" 2>/dev/null || return 0
            sleep 1
        done
        kill -9 "$pid" 2>/dev/null || true
    fi
}

find_app_pids() {
    local app_path="$1"
    pgrep -f "$app_path/Contents/MacOS/kitsune-vala" 2>/dev/null || true
}

wait_for_pid_from_app_path() {
    local app_path="$1"
    local pid=""
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pid="$(find_app_pids "$app_path" | awk 'NF {print; exit}')"
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            echo "$pid"
            return 0
        fi
        sleep 1
    done
    return 1
}

make_pixbuf_cache() {
    local resources="$1"
    local template="$resources/gdk-pixbuf/loaders.cache"
    local cache
    cache="$(mktemp -t kitsune-pixbuf-cache)"

    if grep -q "@RESOURCES@" "$template" 2>/dev/null; then
        sed "s|@RESOURCES@|$resources|g" "$template" > "$cache"
    else
        cp "$template" "$cache"
    fi

    echo "$cache"
}

run_for_smoke_window() {
    local pid="$1"
    local seconds="$2"
    local log_file="$3"
    local label="$4"

    for _ in $(seq 1 "$seconds"); do
        if ! kill -0 "$pid" 2>/dev/null; then
            local exit_code=0
            wait "$pid" 2>/dev/null || exit_code=$?
            fail_with_log "$label exited before the smoke window (exit code $exit_code)" "$log_file"
        fi
        sleep 1
    done
}

run_native_probe() {
    local app_path="$1"
    local label="$2"
    local binary="$app_path/Contents/MacOS/kitsune-vala"
    local dir bundle resources pixbuf_cache log exit_code home

    dir="$(cd "$(dirname "$binary")" && pwd)"
    bundle="$(dirname "$dir")"
    resources="$bundle/Resources"
    pixbuf_cache="$(make_pixbuf_cache "$resources")"
    log="$(mktemp -t kitsune-native-probe)"
    home="$(mktemp -d)"

    set +e
    bundle_env_args "$home" "$pixbuf_cache"
    env -i "${BUNDLE_ENV[@]}" "$binary" --version >"$log" 2>&1
    exit_code=$?
    set -e

    if [ "$exit_code" -ne 0 ]; then
        fail_with_log "$label native --version probe failed (exit code $exit_code)" "$log"
    fi

    sed -n '1,40p' "$log" | indent
}

# ── 1. Check for Homebrew leaks in dylibs and bundled binaries ───────────────
echo ""
echo "-- Checking dylib install names..."
LEAKS=$(find "$APP" -type f \( -name "*.dylib" -o -name "*.so" \) \
    -exec sh -c 'otool -L "$1" 2>/dev/null | tail -n +3 | grep "^\t/" \
        | grep -v "^\t/usr/lib\|^\t/System\|^\t@executable_path\|^\t@loader_path" \
        | grep -q . && echo "$1"' _ {} \; 2>/dev/null)
SCANNER_LEAKS=$(find "$APP/Contents/Resources/libexec" -type f \
    -exec sh -c 'otool -L "$1" 2>/dev/null | tail -n +3 | grep "^\t/" \
        | grep -v "^\t/usr/lib\|^\t/System\|^\t@executable_path\|^\t@loader_path" \
        | grep -q . && echo "$1"' _ {} \; 2>/dev/null)
if [ -n "$LEAKS" ] || [ -n "$SCANNER_LEAKS" ]; then
    echo "FAIL: Found absolute-path leaks:"
    { [ -n "$LEAKS" ] && echo "$LEAKS"; [ -n "$SCANNER_LEAKS" ] && echo "$SCANNER_LEAKS"; } \
        | while IFS= read -r f; do echo "  $f"; done
    exit 1
fi
echo "PASS: No Homebrew path leaks"

# ── 2. Verify key bundle files exist ──────────────────────────────────────────
echo ""
echo "-- Checking bundle structure..."
for required in \
    "$APP/Contents/MacOS/kitsune" \
    "$APP/Contents/MacOS/kitsune-vala" \
    "$APP/Contents/Info.plist" \
    "$APP/Contents/Resources/glib-2.0/schemas" \
    "$APP/Contents/Resources/glib-2.0/modules" \
    "$APP/Contents/Resources/gstreamer-1.0" \
    "$APP/Contents/Resources/icons" \
    "$APP/Contents/Resources/app"; do
    if [ ! -e "$required" ]; then
        echo "FAIL: Missing $required"
        exit 1
    fi
done
echo "PASS: Bundle structure OK"

# ── 2b. WebP loader present in the shipped cache ──────────────────────────────
echo ""
echo "-- Checking webp loader in loaders.cache..."
if ! grep -q webp "$RESOURCES/gdk-pixbuf/loaders.cache"; then
    echo "FAIL: webp loader missing from $RESOURCES/gdk-pixbuf/loaders.cache"
    exit 1
fi
echo "PASS: webp loader present"

# ── 2c. GIO TLS backend modules present ───────────────────────────────────────
echo ""
echo "-- Checking GIO TLS modules..."
if ! ls "$RESOURCES/glib-2.0/modules/"libgio.tls* >/dev/null 2>&1; then
    echo "FAIL: no libgio.tls* modules in $RESOURCES/glib-2.0/modules"
    exit 1
fi
echo "PASS: GIO TLS modules present"

# ── 3. Native executable runs in isolation ────────────────────────────────────
echo ""
echo "-- Testing native executable (isolated env)..."

PROBE_LOG="$(mktemp -t kitsune-probe)"
PROBE_HOME="$(mktemp -d)"
set +e
bundle_env_args "$PROBE_HOME" "$(make_pixbuf_cache "$RESOURCES")"
env -i "${BUNDLE_ENV[@]}" "$APP_BINARY" --version >"$PROBE_LOG" 2>&1
PROBE_EXIT=$?
set -e

sed -n '1,40p' "$PROBE_LOG" | indent

if [ "$PROBE_EXIT" -ne 0 ]; then
    fail_with_log "Native executable probe failed (exit code $PROBE_EXIT)" "$PROBE_LOG"
fi
if ! grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' "$PROBE_LOG"; then
    fail_with_log "Native executable did not print a version" "$PROBE_LOG"
fi
echo "PASS: Native executable runs and reports its version"

# ── 4. Launch the bundled app executable in a minimal environment ─────────────
echo ""
echo "-- Testing .app launcher startup (isolated env)..."

LAUNCH_LOG="$(mktemp -t kitsune-launcher)"
LAUNCH_HOME="$(mktemp -d)"
set +e
bundle_env_args "$LAUNCH_HOME" "$(make_pixbuf_cache "$RESOURCES")"
env -i "${BUNDLE_ENV[@]}" "$APP_BINARY" >"$LAUNCH_LOG" 2>&1 &
LAUNCH_PID=$!
set -e

run_for_smoke_window "$LAUNCH_PID" "$SMOKE_SECONDS" "$LAUNCH_LOG" "Bundled launcher"
cleanup_pid "$LAUNCH_PID"
wait "$LAUNCH_PID" 2>/dev/null || true

if [ -s "$LAUNCH_LOG" ]; then
    sed -n '1,160p' "$LAUNCH_LOG" | indent
fi
echo "PASS: Bundled launcher stayed alive for ${SMOKE_SECONDS}s"

# ── 4b. Launch through the shell launcher ─────────────────────────────────────
echo ""
echo "-- Testing shell launcher startup (isolated env)..."

LAUNCHER_LOG="$(mktemp -t kitsune-launcher-sh)"
LAUNCHER_HOME="$(mktemp -d)"
set +e
bundle_env_args "$LAUNCHER_HOME" "$(make_pixbuf_cache "$RESOURCES")"
env -i "${BUNDLE_ENV[@]}" "$APP_LAUNCHER" >"$LAUNCHER_LOG" 2>&1 &
LAUNCHER_PID=$!
set -e

run_for_smoke_window "$LAUNCHER_PID" "$SMOKE_SECONDS" "$LAUNCHER_LOG" "Shell launcher"
cleanup_pid "$LAUNCHER_PID"
wait "$LAUNCHER_PID" 2>/dev/null || true

if [ -s "$LAUNCHER_LOG" ]; then
    sed -n '1,160p' "$LAUNCHER_LOG" | indent
fi
echo "PASS: Shell launcher stayed alive for ${SMOKE_SECONDS}s"

# ── 5. Launch the app from the DMG with macOS open ────────────────────────────
# NOTE: the open -n leg cannot override HOME (LaunchServices), so the mounted
# app may touch the real user profile; the probes above use temp HOMEs.
echo ""
echo "-- Testing DMG/open startup..."

if [ -z "$DMG" ] || [ ! -f "$DMG" ]; then
    echo "FAIL: DMG not found. Expected dist/Kitsune-*.dmg or DMG_PATH=/path/to/file.dmg"
    exit 1
fi

ATTACH_LOG="$(mktemp -t kitsune-dmg-attach)"
set +e
hdiutil attach -nobrowse -readonly "$DMG" >"$ATTACH_LOG" 2>&1
ATTACH_EXIT=$?
set -e

if [ "$ATTACH_EXIT" -ne 0 ]; then
    fail_with_log "Failed to mount DMG (exit code $ATTACH_EXIT)" "$ATTACH_LOG"
fi

MOUNT_POINT="$(awk '/\/Volumes\// {print substr($0, index($0, "/Volumes/"))}' "$ATTACH_LOG" | tail -1)"
if [ -z "$MOUNT_POINT" ] || [ ! -d "$MOUNT_POINT" ]; then
    fail_with_log "DMG mounted, but mount point was not detected" "$ATTACH_LOG"
fi

DMG_PID=""
cleanup_dmg() {
    cleanup_pid "$DMG_PID"
    if [ -n "$MOUNT_POINT" ]; then
        hdiutil detach "$MOUNT_POINT" >/dev/null 2>&1 || true
    fi
}
trap cleanup_dmg EXIT

MOUNTED_APP="$MOUNT_POINT/$APP_NAME.app"
if [ ! -d "$MOUNTED_APP" ]; then
    fail_with_log "Mounted DMG does not contain $APP_NAME.app" "$ATTACH_LOG"
fi

echo "    Mounted native probe:"
run_native_probe "$MOUNTED_APP" "Mounted DMG app"

OPEN_LOG="$(mktemp -t kitsune-open)"
set +e
/usr/bin/open -n "$MOUNTED_APP" >"$OPEN_LOG" 2>&1
OPEN_EXIT=$?
set -e

if [ "$OPEN_EXIT" -ne 0 ]; then
    fail_with_log "open failed for mounted app (exit code $OPEN_EXIT)" "$OPEN_LOG"
fi

if ! DMG_PID="$(wait_for_pid_from_app_path "$MOUNTED_APP")"; then
    fail_with_log "Could not find a running Kitsune process from mounted DMG" "$OPEN_LOG"
fi

run_for_smoke_window "$DMG_PID" "$SMOKE_SECONDS" "$OPEN_LOG" "Mounted DMG app"
cleanup_dmg
trap - EXIT

echo "PASS: DMG app stayed alive for ${SMOKE_SECONDS}s"

# ── 6. Summary ────────────────────────────────────────────────────────────────
echo ""
echo "══════════════════════════════════════════"
echo "  PASSED: App is self-contained and ready for distribution."
echo "══════════════════════════════════════════"
