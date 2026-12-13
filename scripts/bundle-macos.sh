#!/usr/bin/env bash
# bundle-macos.sh - Creates a self-contained native Kitsune.app for macOS.
# Builds the Vala executable (kitsune-vala) and bundles GTK4/Adwaita/
# JsonGLib/Soup/GStreamer plus resources, schemas, locales, icons and a DMG.
# No Python runtime is shipped.
set -euo pipefail
cd "$(dirname "$0")/.."

BREW="${HOMEBREW_PREFIX:-/opt/homebrew}"
APP_VERSION="$(grep "version:" meson.build | head -1 | grep -oE "[0-9]+\.[0-9]+\.[0-9]+")"
APP_NAME="Kitsune"
APP_ID="net.armatik.Kitsune"
DIST_DIR="dist"
BUILD_DIR="_build-macos"

APP="$DIST_DIR/$APP_NAME.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
FRAMEWORKS="$CONTENTS/Frameworks"

echo "==> Kitsune $APP_VERSION native macOS bundle"

# ── 1. Clean & create structure ──────────────────────────────────────────────
chmod -R u+w "$DIST_DIR" 2>/dev/null || true
rm -rf "$DIST_DIR"
mkdir -p "$MACOS" "$RESOURCES" "$FRAMEWORKS"

# ── 2. Build the native Vala app (release, Vala enabled) ────────────────────
echo "==> Building kitsune-vala (release)..."
if [ -d "$BUILD_DIR" ]; then
    PATH="$BREW/bin:$PATH" command meson configure "$BUILD_DIR" \
        -Dprefix="$(pwd)/$BUILD_DIR/testdir" \
        -Dbuildtype=release \
        -Dvala=enabled || {
            echo "WARNING: meson configure on reused $BUILD_DIR failed" >&2
        }
else
    PATH="$BREW/bin:$PATH" command meson setup "$BUILD_DIR" \
        --prefix="$(pwd)/$BUILD_DIR/testdir" \
        --buildtype=release \
        -Dvala=enabled
fi
PATH="$BREW/bin:$PATH" ninja -C "$BUILD_DIR" install

VALA_BIN="$BUILD_DIR/testdir/bin/kitsune-vala"
if [ ! -x "$VALA_BIN" ]; then
    echo "ERROR: $VALA_BIN was not produced by the install step" >&2
    exit 1
fi

# ── 3. Copy app data ─────────────────────────────────────────────────────────
echo "==> Copying app data..."
cp -r "$BUILD_DIR/testdir/share/kitsune/." "$RESOURCES/app/"
mkdir -p "$RESOURCES/locale" "$RESOURCES/glib-2.0"
cp -r "$BUILD_DIR/testdir/share/locale/." "$RESOURCES/locale/" 2>/dev/null || true
if [ ! -f "$RESOURCES/locale/ru/LC_MESSAGES/kitsune.mo" ]; then
    echo "ERROR: Russian catalog missing from $RESOURCES/locale" >&2
    exit 1
fi
cp -r "$BUILD_DIR/testdir/share/glib-2.0/schemas" "$RESOURCES/glib-2.0/"
gtk4_schemas_copied=0
for schema in "$BREW/share/glib-2.0/schemas/org.gtk.gtk4.Settings"*.xml; do
    [ -f "$schema" ] && cp "$schema" "$RESOURCES/glib-2.0/schemas/" && gtk4_schemas_copied=1
done
[ "$gtk4_schemas_copied" -eq 1 ] || echo "  WARNING: no gtk4 settings schemas found in $BREW"
"$BREW/bin/glib-compile-schemas" --strict "$RESOURCES/glib-2.0/schemas/"

# GIO TLS backend modules (glib-networking) for Soup3 HTTPS
mkdir -p "$RESOURCES/glib-2.0/modules"
cp -r "$BREW/lib/glib-2.0/modules/." "$RESOURCES/glib-2.0/modules/" 2>/dev/null || true

# ── 4. Copy icons ─────────────────────────────────────────────────────────────
echo "==> Copying icons..."
mkdir -p "$RESOURCES/icons/hicolor/scalable/apps"
cp "data/icons/hicolor/scalable/apps/$APP_ID.svg" \
   "$RESOURCES/icons/hicolor/scalable/apps/"

mkdir -p "$RESOURCES/icons/hicolor/scalable/actions"
cp "$BUILD_DIR/testdir/share/icons/hicolor/scalable/actions/"*.svg \
   "$RESOURCES/icons/hicolor/scalable/actions/" 2>/dev/null || true

ADWAITA_SRC="$BREW/share/icons/Adwaita"
mkdir -p "$RESOURCES/icons/Adwaita"
if [ -d "$ADWAITA_SRC/symbolic" ]; then
    cp -r "$ADWAITA_SRC/symbolic" "$RESOURCES/icons/Adwaita/"
elif [ -d "$ADWAITA_SRC/scalable" ]; then
    cp -r "$ADWAITA_SRC/scalable" "$RESOURCES/icons/Adwaita/"
fi
cp "$ADWAITA_SRC/index.theme" "$RESOURCES/icons/Adwaita/" 2>/dev/null || true

cp "$BREW/share/icons/hicolor/index.theme" "$RESOURCES/icons/hicolor/" 2>/dev/null || true
"$BREW/bin/gtk4-update-icon-cache" -q -t -f "$RESOURCES/icons/hicolor" 2>/dev/null || true

# ── 5. Install the native executable and shell launcher ──────────────────────
echo "==> Installing native executable and launcher..."
cp "$VALA_BIN" "$MACOS/kitsune-vala"
chmod +x "$MACOS/kitsune-vala"

cat > "$MACOS/kitsune" << 'LAUNCHER_EOF'
#!/usr/bin/env bash
DIR="$(cd "$(dirname "$0")" && pwd)"
BUNDLE="$(dirname "$DIR")"
RESOURCES="$BUNDLE/Resources"
FRAMEWORKS="$BUNDLE/Frameworks"

LOADERS_CACHE_TEMPLATE="$RESOURCES/gdk-pixbuf/loaders.cache"
LOADERS_CACHE_DIR="${TMPDIR:-/tmp}/net.armatik.Kitsune"
LOADERS_CACHE="$LOADERS_CACHE_DIR/gdk-pixbuf-loaders.cache"
mkdir -p "$LOADERS_CACHE_DIR" 2>/dev/null || true
if grep -q "@RESOURCES@" "$LOADERS_CACHE_TEMPLATE" 2>/dev/null; then
    sed "s|@RESOURCES@|$RESOURCES|g" "$LOADERS_CACHE_TEMPLATE" > "$LOADERS_CACHE" 2>/dev/null \
        || LOADERS_CACHE="$LOADERS_CACHE_TEMPLATE"
else
    LOADERS_CACHE="$LOADERS_CACHE_TEMPLATE"
fi

export DYLD_FRAMEWORK_PATH="$FRAMEWORKS"
export DYLD_LIBRARY_PATH="$FRAMEWORKS"
export GSETTINGS_SCHEMA_DIR="$RESOURCES/glib-2.0/schemas"
export XDG_DATA_DIRS="$RESOURCES"
export KITSUNE_LOCALEDIR="$RESOURCES/locale"
export GIO_MODULE_DIR="$RESOURCES/glib-2.0/modules"
export GDK_PIXBUF_MODULE_FILE="$LOADERS_CACHE"
export GST_PLUGIN_PATH="$RESOURCES/gstreamer-1.0"
export GST_PLUGIN_SYSTEM_PATH=""
export GST_PLUGIN_SCANNER="$RESOURCES/libexec/gstreamer-1.0/gst-plugin-scanner"
[ -f "$RESOURCES/ssl/cert.pem" ] && export SSL_CERT_FILE="$RESOURCES/ssl/cert.pem"
export DCONF_PROFILE=/dev/null

exec "$DIR/kitsune-vala" "$@"
LAUNCHER_EOF
chmod +x "$MACOS/kitsune"

# ── 6. Copy shared dylibs ────────────────────────────────────────────────────
echo "==> Copying GTK4/Adwaita/JsonGLib/Soup/GStreamer dylibs..."
copy_dylib() {
    local pkg="$1"
    local stem="$2"
    local required="${3:-no}"
    local found=""
    local dirs=("$BREW/lib")
    [ -d "$BREW/opt/$pkg/lib" ] && dirs=("$BREW/opt/$pkg/lib" "${dirs[@]}")
    found="$(find "${dirs[@]}" -maxdepth 1 -name "${stem}*.dylib" 2>/dev/null \
        | sort -V | tail -1)" || true
    if [ -n "$found" ]; then
        cp -n "$found" "$FRAMEWORKS/" 2>/dev/null || true
    elif [ "$required" = "yes" ]; then
        echo "ERROR: not found: $pkg/$stem" >&2
        exit 1
    else
        echo "  WARNING: not found: $pkg/$stem"
    fi
}

copy_dylib "gtk4"        "libgtk-4"
copy_dylib "libadwaita"  "libadwaita-1"
copy_dylib "glib"        "libglib-2.0"
copy_dylib "glib"        "libgobject-2.0"
copy_dylib "glib"        "libgio-2.0"
copy_dylib "glib"        "libgmodule-2.0"
copy_dylib "glib"        "libgirepository-2.0"
copy_dylib "json-glib"   "libjson-glib-1.0"
copy_dylib "pango"       "libpango-1.0"
copy_dylib "pango"       "libpangocairo-1.0"
copy_dylib "pango"       "libpangoft2-1.0"
copy_dylib "cairo"       "libcairo.2"
copy_dylib "cairo"       "libcairo-gobject.2"
copy_dylib "cairo"       "libcairo-script-interpreter"
copy_dylib "harfbuzz"    "libharfbuzz.0"
copy_dylib "harfbuzz"    "libharfbuzz-subset"
copy_dylib "fribidi"     "libfribidi"
PIXBUF_PREFIX="${PIXBUF_PREFIX:-$BREW}"
if [ "$PIXBUF_PREFIX" != "$BREW" ]; then
    cp -n "$PIXBUF_PREFIX"/lib/libgdk_pixbuf-2.0*.dylib "$FRAMEWORKS/" 2>/dev/null || true
else
    copy_dylib "gdk-pixbuf"  "libgdk_pixbuf-2.0"
fi
copy_dylib "libepoxy"    "libepoxy"
copy_dylib "graphene"    "libgraphene-1.0"
copy_dylib "fontconfig"  "libfontconfig"
copy_dylib "freetype"    "libfreetype"
copy_dylib "gettext"     "libintl"
copy_dylib "libpng"      "libpng16"
copy_dylib "jpeg-turbo"  "libjpeg"
copy_dylib "libtiff"     "libtiff"
copy_dylib "webp"        "libwebp.7"
copy_dylib "webp"        "libwebpdemux"
copy_dylib "webp"        "libwebpmux"
copy_dylib "webp"        "libsharpyuv"
copy_dylib "pcre2"       "libpcre2-8"
copy_dylib "lzo"         "liblzo2"
copy_dylib "pixman"      "libpixman-1"
copy_dylib "brotli"      "libbrotlidec"
copy_dylib "brotli"      "libbrotlicommon"
copy_dylib "libsoup"     "libsoup-3.0"
copy_dylib "gnutls"      "libgnutls" yes

# GStreamer libraries — copy all libgst*.dylib from Homebrew
find -L "$BREW/lib" -maxdepth 1 -type f -name "libgst*.dylib" \
    -exec cp -n {} "$FRAMEWORKS/" \; 2>/dev/null || true
copy_dylib "gstreamer"   "libgstreamer-1.0"

# Native Keychain token store: no libsecret on macOS (meson builds
# SecretTokenStore only on Linux).

# Recursively collect transitive deps with dylibbundler
echo "==> Running dylibbundler..."
SEARCH_FLAGS=(
    -s "$BREW/lib"
    -s "$BREW/opt/gtk4/lib"
    -s "$BREW/opt/libadwaita/lib"
    -s "$BREW/opt/glib/lib"
    -s "$BREW/opt/json-glib/lib"
    -s "$BREW/opt/pango/lib"
    -s "$BREW/opt/cairo/lib"
    -s "$BREW/opt/harfbuzz/lib"
    -s "$BREW/opt/gdk-pixbuf/lib"
    -s "$BREW/opt/fontconfig/lib"
    -s "$BREW/opt/freetype/lib"
    -s "$BREW/opt/gettext/lib"
    -s "$BREW/opt/graphene/lib"
    -s "$BREW/opt/libepoxy/lib"
    -s "$BREW/opt/fribidi/lib"
    -s "$BREW/opt/libpng/lib"
    -s "$BREW/opt/jpeg-turbo/lib"
    -s "$BREW/opt/libtiff/lib"
    -s "$BREW/opt/pcre2/lib"
    -s "$BREW/opt/lzo/lib"
    -s "$BREW/opt/pixman/lib"
    -s "$BREW/opt/brotli/lib"
    -s "$BREW/opt/webp/lib"
    -s "$BREW/opt/gstreamer/lib"
    -s "$BREW/opt/libsoup/lib"
    -i /usr/lib
    -i /System
)

# ── 7. GStreamer plugins (copy BEFORE dylibbundler) ──────────────────────────
echo "==> Copying GStreamer plugins..."
GST_DEST="$RESOURCES/gstreamer-1.0"
mkdir -p "$GST_DEST"
find -L "$BREW/lib/gstreamer-1.0" -maxdepth 1 -type f -name "*.dylib" \
    -exec cp {} "$GST_DEST/" \;

if [ -d "$BREW/lib/gstreamer-1.0-gtk4" ]; then
    cp -n "$BREW/lib/gstreamer-1.0-gtk4/"*.dylib "$GST_DEST/" 2>/dev/null || true
fi

GST_SCANNER_SRC="$(find "$BREW/Cellar/gstreamer" -path '*/libexec/gstreamer-1.0/gst-plugin-scanner' 2>/dev/null | head -1)"
if [ -n "$GST_SCANNER_SRC" ] && [ -f "$GST_SCANNER_SRC" ]; then
    mkdir -p "$RESOURCES/libexec/gstreamer-1.0"
    cp "$GST_SCANNER_SRC" "$RESOURCES/libexec/gstreamer-1.0/"
    chmod +x "$RESOURCES/libexec/gstreamer-1.0/gst-plugin-scanner"
    echo "   gst-plugin-scanner copied"
else
    echo "   WARNING: gst-plugin-scanner not found"
fi

# CA certificates for Soup3 HTTPS
mkdir -p "$RESOURCES/ssl"
if [ -f "$BREW/etc/ca-certificates/cert.pem" ]; then
    cp "$BREW/etc/ca-certificates/cert.pem" "$RESOURCES/ssl/cert.pem"
else
    echo "  WARNING: CA certificate not found at $BREW/etc/ca-certificates/cert.pem" >&2
fi

FRAMEWORK_DYLIBS=()
for dylib in "$FRAMEWORKS"/*.dylib; do
    [ -f "$dylib" ] && FRAMEWORK_DYLIBS+=(-x "$dylib")
done
GST_PLUGIN_FILES=()
for plugin in "$GST_DEST"/*.dylib; do
    [ -f "$plugin" ] && GST_PLUGIN_FILES+=(-x "$plugin")
done
SCANNER_BIN="$RESOURCES/libexec/gstreamer-1.0/gst-plugin-scanner"

dylibbundler -b -of \
    -x "$MACOS/kitsune-vala" \
    -x "$SCANNER_BIN" \
    ${GST_PLUGIN_FILES[@]+"${GST_PLUGIN_FILES[@]}"} \
    ${FRAMEWORK_DYLIBS[@]+"${FRAMEWORK_DYLIBS[@]}"} \
    -d "$FRAMEWORKS/" \
    -p "@executable_path/../Frameworks/" \
    "${SEARCH_FLAGS[@]}" 2>/dev/null || true

# Deduplicate LC_RPATH entries (macOS refuses duplicate rpaths)
echo "==> Deduplicating LC_RPATH entries..."
dedup_rpaths() {
    local f="$1"
    local all_rpaths dupes dup count to_remove
    all_rpaths=$(otool -l "$f" | awk '/cmd LC_RPATH/{getline; getline; print $2}')
    dupes=$(echo "$all_rpaths" | sort | uniq -d)
    for dup in $dupes; do
        count=$(echo "$all_rpaths" | grep -F -c "$dup")
        to_remove=$((count - 1))
        for i in $(seq 1 $to_remove); do
            install_name_tool -delete_rpath "$dup" "$f" 2>/dev/null || true
        done
    done
}

find "$FRAMEWORKS" "$RESOURCES/gstreamer-1.0" "$RESOURCES/libexec" \
     -type f \( -name "*.dylib" -o -name "*.so" \) \
     -print0 2>/dev/null | while IFS= read -r -d '' f; do
    dedup_rpaths "$f"
done

# ── 8. gdk-pixbuf loaders ────────────────────────────────────────────────────
echo "==> Copying pixbuf loaders..."
PIXBUF_SRC="$PIXBUF_PREFIX/lib/gdk-pixbuf-2.0/2.10.0/loaders"
PIXBUF_DEST="$RESOURCES/gdk-pixbuf/2.10.0/loaders"
mkdir -p "$PIXBUF_DEST"
find -L "$PIXBUF_SRC" \( -name "*.so" -o -name "*.dylib" \) \
    -exec cp -L {} "$PIXBUF_DEST/" \; 2>/dev/null || true

WEBP_LOADER_SRC="$BREW/opt/webp-pixbuf-loader/lib/gdk-pixbuf-2.0"
if [ -d "$WEBP_LOADER_SRC" ]; then
    find -L "$WEBP_LOADER_SRC" \( -name "*.so" -o -name "*.dylib" \) \
        -exec cp -L {} "$PIXBUF_DEST/" \; 2>/dev/null || true
else
    echo "  WARNING: webp-pixbuf-loader keg not found, no webp support"
fi

LOADERS_CACHE="$RESOURCES/gdk-pixbuf/loaders.cache"
QUERY_LOADERS="$PIXBUF_PREFIX/bin/gdk-pixbuf-query-loaders"
[ -x "$QUERY_LOADERS" ] || QUERY_LOADERS="$BREW/bin/gdk-pixbuf-query-loaders"
"$QUERY_LOADERS" "$PIXBUF_DEST/"*.so > "$LOADERS_CACHE" || true
if [ -f "$PIXBUF_SRC/libpixbufloader-webp.so" ] && \
   ! grep -q webp "$LOADERS_CACHE"; then
    echo "  WARNING: webp loader present but missing from loaders.cache"
fi
if [ ! -f "$PIXBUF_SRC/libpixbufloader-webp.so" ]; then
    echo "  WARNING: webp pixbuf loader not shipped by gdk-pixbuf bottle"
fi
sed -i '' "s|$(pwd)/$RESOURCES|@RESOURCES@|g" "$LOADERS_CACHE" 2>/dev/null || true
sed -i '' "s|$BREW/lib/gdk-pixbuf-2.0|@RESOURCES@/gdk-pixbuf|g" "$LOADERS_CACHE" 2>/dev/null || true
sed -i '' "s|$RESOURCES|@RESOURCES@|g" "$LOADERS_CACHE" 2>/dev/null || true

# ── 8b. Fix remaining Homebrew references in ALL dylibs/so ───────────────────
echo "==> Fixing leftover Homebrew references..."
FIXED_COUNT=0
while IFS= read -r -d '' file; do
    dedup_rpaths "$file"
    base=$(basename "$file")

    current_id=$(otool -D "$file" 2>/dev/null | tail -1)
    if [ -n "$current_id" ] && [ "$current_id" != "@executable_path/../Frameworks/$base" ] \
       && echo "$current_id" | grep -q "$BREW"; then
        install_name_tool -id "@executable_path/../Frameworks/$base" "$file" 2>/dev/null || true
    fi

    otool -L "$file" 2>/dev/null \
        | awk -v brew="$BREW" 'index($0, "\t" brew) == 1 {print $1}' \
        | while read -r dep; do
            dep_base=$(basename "$dep")
            install_name_tool -change "$dep" "@executable_path/../Frameworks/$dep_base" "$file" 2>/dev/null || true
        done
    FIXED_COUNT=$((FIXED_COUNT + 1))
done < <(find "$FRAMEWORKS" "$RESOURCES/gstreamer-1.0" "$RESOURCES/gdk-pixbuf" "$RESOURCES/libexec" \
    -type f \( -name "*.dylib" -o -name "*.so" -o -name "gst-plugin-scanner" \) -print0 2>/dev/null)
echo "   Processed $FIXED_COUNT files"

# ── 9. Create Info.plist ─────────────────────────────────────────────────────
echo "==> Creating Info.plist..."
cat > "$CONTENTS/Info.plist" << PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>       <string>kitsune</string>
  <key>CFBundleIdentifier</key>       <string>$APP_ID</string>
  <key>CFBundleName</key>             <string>Kitsune</string>
  <key>CFBundleDisplayName</key>      <string>Kitsune</string>
  <key>CFBundleVersion</key>          <string>$APP_VERSION</string>
  <key>CFBundleShortVersionString</key><string>$APP_VERSION</string>
  <key>CFBundleIconFile</key>         <string>kitsune</string>
  <key>CFBundlePackageType</key>      <string>APPL</string>
  <key>LSMinimumSystemVersion</key>   <string>13.0</string>
  <key>NSHighResolutionCapable</key>  <true/>
  <key>NSRequiresAquaSystemAppearance</key><false/>
  <key>NSHumanReadableCopyright</key> <string>Copyright © 2024-2026 Anton Palgunov. GPL-3.0-or-later.</string>
</dict>
</plist>
PLIST_EOF

printf "APPL????" > "$CONTENTS/PkgInfo"

# ── 10. Create ICNS icon ──────────────────────────────────────────────────────
echo "==> Creating ICNS icon..."
SVG_SRC="data/icons/hicolor/scalable/apps/$APP_ID.svg"
ICONSET_DIR="$RESOURCES/kitsune.iconset"
mkdir -p "$ICONSET_DIR"

for size in 16 32 64 128 256 512; do
    rsvg-convert -w "$size" -h "$size" "$SVG_SRC" \
        > "$ICONSET_DIR/icon_${size}x${size}.png" 2>/dev/null || true
    dbl=$((size * 2))
    [ $size -le 256 ] && rsvg-convert -w "$dbl" -h "$dbl" "$SVG_SRC" \
        > "$ICONSET_DIR/icon_${size}x${size}@2x.png" 2>/dev/null || true
done

iconutil -c icns -o "$RESOURCES/kitsune.icns" "$ICONSET_DIR" 2>/dev/null \
    && echo "   ICNS created" || echo "   WARNING: iconutil failed"
rm -rf "$ICONSET_DIR"

# ── 10b. Dylib compatibility aliases ─────────────────────────────────────────
echo "==> Creating dylib compatibility aliases..."
ALIAS_COUNT=0
link_dylib_alias() {
    local alias="$1"
    local target="$2"
    if [ -f "$FRAMEWORKS/$target" ] && [ ! -e "$FRAMEWORKS/$alias" ]; then
        (cd "$FRAMEWORKS" && ln -s "$target" "$alias")
        ALIAS_COUNT=$((ALIAS_COUNT + 1))
        echo "   $alias -> $target"
    fi
}

while IFS= read -r dylib; do
    dylib_base="$(basename "$dylib")"
    if [[ "$dylib_base" =~ ^(.+)\.([0-9]+)\.[0-9].*\.dylib$ ]]; then
        link_dylib_alias "${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.dylib" "$dylib_base"
    fi
done < <(find "$FRAMEWORKS" -maxdepth 1 -type f -name "*.dylib" -print 2>/dev/null)

while IFS= read -r -d '' binary; do
    otool -L "$binary" 2>/dev/null \
        | awk '/^\t@executable_path\/\.\.\/Frameworks\// {print $1}' \
        | while read -r dep; do
            dep_base="$(basename "$dep")"
            dep_stem="${dep_base%.dylib}"
            if [ -e "$FRAMEWORKS/$dep_base" ]; then
                continue
            fi
            target="$(find "$FRAMEWORKS" -maxdepth 1 -type f -name "$dep_stem.*.dylib" \
                | sort -V | tail -1)"
            if [ -n "$target" ]; then
                link_dylib_alias "$dep_base" "$(basename "$target")"
            fi
        done
done < <(find "$FRAMEWORKS" "$RESOURCES/gstreamer-1.0" "$RESOURCES/gdk-pixbuf" "$RESOURCES/libexec" \
    -type f \( -name "*.dylib" -o -name "*.so" \) -print0 2>/dev/null)

echo "   Created $ALIAS_COUNT aliases"

# ── 11. Ad-hoc code sign ─────────────────────────────────────────────────────
echo "==> Ad-hoc signing..."
find "$FRAMEWORKS" "$CONTENTS" \
    \( -name "*.dylib" -o -name "*.so" \) \
    -exec codesign --force --sign - {} \; 2>/dev/null || true
codesign --force --sign - "$MACOS/kitsune-vala" 2>/dev/null || true
codesign --force --sign - "$MACOS/kitsune" 2>/dev/null || true
codesign --force --deep --sign - "$APP" 2>/dev/null \
    && echo "   Signed (ad-hoc)" || echo "   WARNING: codesign failed"
codesign --verify --deep --strict "$APP" || {
    echo "ERROR: codesign --verify failed" >&2
    exit 1
}

# ── 12. Summary & DMG ─────────────────────────────────────────────────────────
echo ""
echo "==> Bundle summary:"
du -sh "$FRAMEWORKS" "$RESOURCES" "$MACOS"
echo "Total:"
du -sh "$APP"

echo ""
echo "==> Creating DMG..."
DMG_NAME="$APP_NAME-$APP_VERSION.dmg"
rm -f "$DIST_DIR/$DMG_NAME"

hdiutil create \
    -volname "Kitsune" \
    -srcfolder "$APP" \
    -ov -format UDZO \
    "$DIST_DIR/$DMG_NAME"

# ── 13. Release smoke test ───────────────────────────────────────────────────
echo ""
echo "==> Running isolated app smoke tests..."
scripts/test-isolated.sh

echo ""
echo "══════════════════════════════════════════"
echo "  Done!"
echo "  App:  $APP"
echo "  DMG:  $DIST_DIR/$DMG_NAME"
echo "══════════════════════════════════════════"
