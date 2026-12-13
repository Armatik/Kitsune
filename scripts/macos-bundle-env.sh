#!/usr/bin/env bash
# macos-bundle-env.sh - shared environment helpers for the native Kitsune.app
# bundle and its isolated smoke test. Sourced, not executed.
#
# Usage:
#   . scripts/macos-bundle-env.sh <bundle-path>
# Sets BUNDLE/CONTENTS/MACOS/RESOURCES/FRAMEWORKS/APP_BINARY/APP_ID/APP_NAME
# and defines bundle_env_args (prints env -i argument lines).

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

# bundle_env_args prints the isolated environment for env -i.
bundle_env_args() {
    local home="$1"
    cat <<EOF
HOME=$home
TMPDIR=\${TMPDIR:-/tmp}
TERM=\${TERM:-xterm-256color}
PATH=/usr/bin:/bin:/usr/sbin:/sbin
DYLD_FRAMEWORK_PATH=$FRAMEWORKS
DYLD_LIBRARY_PATH=$FRAMEWORKS
GSETTINGS_SCHEMA_DIR=$RESOURCES/glib-2.0/schemas
XDG_DATA_DIRS=$RESOURCES
GDK_PIXBUF_MODULE_FILE=\$GDK_PIXBUF_MODULE_FILE
GST_PLUGIN_PATH=$RESOURCES/gstreamer-1.0
GST_PLUGIN_SYSTEM_PATH=
GST_REGISTRY=$RESOURCES/gstreamer-1.0/registry.bin
GST_PLUGIN_SCANNER=$RESOURCES/libexec/gstreamer-1.0/gst-plugin-scanner
SSL_CERT_FILE=$RESOURCES/ssl/cert.pem
DCONF_PROFILE=/dev/null
EOF
}