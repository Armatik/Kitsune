#!/usr/bin/env bash
# macos-bundle-env.sh - shared environment helpers for the native Kitsune.app
# bundle and its isolated smoke test. Sourced, not executed.
#
# Usage:
#   . scripts/macos-bundle-env.sh <bundle-path>
# Sets BUNDLE/CONTENTS/MACOS/RESOURCES/FRAMEWORKS/APP_BINARY/APP_LAUNCHER/
# APP_ID/APP_NAME and defines bundle_env_args <home> <pixbuf-cache>, which
# prints the env -i argument lines for the bundled app environment.

MACOS_BUNDLE_ENV_SH=1

APP_NAME="Kitsune"
APP_ID="net.armatik.Kitsune"

_bundle_root="$1"
if [ -z "$_bundle_root" ] || [ ! -d "$_bundle_root" ]; then
    echo "ERROR: macos-bundle-env.sh: bundle path required" >&2
    return 1 2>/dev/null || exit 1
fi

BUNDLE="$(cd "$_bundle_root" && pwd)"
CONTENTS="$BUNDLE/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
FRAMEWORKS="$CONTENTS/Frameworks"
APP_BINARY="$MACOS/kitsune-vala"
APP_LAUNCHER="$MACOS/kitsune"

# bundle_env_args <home> <pixbuf-cache>
# Appends KEY=VALUE entries to the global BUNDLE_ENV array for use with env -i.
bundle_env_args() {
    local home="$1"
    local pixbuf_cache="$2"
    BUNDLE_ENV=(
        "HOME=$home"
        "TMPDIR=${TMPDIR:-/tmp}"
        "TERM=${TERM:-xterm-256color}"
        "PATH=/usr/bin:/bin:/usr/sbin:/sbin"
        "DYLD_FRAMEWORK_PATH=$FRAMEWORKS"
        "DYLD_LIBRARY_PATH=$FRAMEWORKS"
        "GSETTINGS_SCHEMA_DIR=$RESOURCES/glib-2.0/schemas"
        "XDG_DATA_DIRS=$RESOURCES"
        "KITSUNE_LOCALEDIR=$RESOURCES/locale"
        "GIO_MODULE_DIR=$RESOURCES/glib-2.0/modules"
        "GDK_PIXBUF_MODULE_FILE=$pixbuf_cache"
        "GST_PLUGIN_PATH=$RESOURCES/gstreamer-1.0"
        "GST_PLUGIN_SYSTEM_PATH="
        "GST_PLUGIN_SCANNER=$RESOURCES/libexec/gstreamer-1.0/gst-plugin-scanner"
        "DCONF_PROFILE=/dev/null"
    )
    if [ -f "$RESOURCES/ssl/cert.pem" ]; then
        BUNDLE_ENV+=("SSL_CERT_FILE=$RESOURCES/ssl/cert.pem")
    fi
}
