#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
export PATH="$ANDROID_HOME/build-tools/36.0.0:$PATH"
jar="$ANDROID_HOME/platforms/android-36/android.jar"
src=.pixiewood/android/app/src/main
out=.pixiewood/package
aux=build-aux/android
assets=.pixiewood/android/app/src/main/assets
mkdir -p "$assets/share/glib-2.0/schemas" "$assets/share/locale/ru/LC_MESSAGES"
cp .pixiewood/bin-aarch64/data/net.armatik.Kitsune.gschema.xml .pixiewood/root/share/glib-2.0/schemas/
glib-compile-schemas --strict --targetdir="$assets/share/glib-2.0/schemas" .pixiewood/root/share/glib-2.0/schemas
cp .pixiewood/bin-aarch64/po/ru/LC_MESSAGES/kitsune.mo "$assets/share/locale/ru/LC_MESSAGES/"
/work/android-ndk-r27c/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip --strip-unneeded -o .pixiewood/root/lib/arm64-v8a/libwebpdecoder.so /work/webp/libwebpdecoder.so

# Rasterize symbolic icons on the host. Android GTK lacks the desktop SVG loader.
dest="$PWD/$assets/share/icons/Adwaita"
(
mkdir -p "$dest/symbolic/actions"
cd "$dest/symbolic/actions"
find /usr/share/icons/Adwaita/symbolic /work/project/data/icons/hicolor/scalable/actions -name '*.svg' -print0 | xargs -0 -P 8 -I{} gtk4-encode-symbolic-svg '{}' 64x64
cat > "$dest/index.theme" <<'END'
[Icon Theme]
Name=Adwaita
Directories=symbolic/actions
Inherits=hicolor

[symbolic/actions]
Size=16
MinSize=8
MaxSize=512
Type=Scalable
Context=Actions
END
)
mkdir -p "$out"
tmp=$(mktemp -d "$out/tmp.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
sed -e 's/<manifest /<manifest package="net.armatik.kitsune" /' \
    -e 's/org.gtk.android.RuntimeApplication/net.armatik.kitsune.KitsuneApplication/' \
    -e 's/android:allowBackup="true"/android:allowBackup="false" android:extractNativeLibs="true" android:usesCleartextTraffic="false"/' \
    -e '/<application /i\  <uses-permission android:name="android.permission.INTERNET"/>' \
    -e '/<application /a\    <activity android:name="net.armatik.kitsune.PlayerActivity" android:exported="false" android:theme="@android:style/Theme.Material.NoActionBar" android:configChanges="orientation|screenSize|smallestScreenSize|keyboardHidden" android:enableOnBackInvokedCallback="true"/>' \
    "$src/AndroidManifest.xml" > "$tmp/AndroidManifest.xml"

aapt2 compile --dir "$src/res" -o "$tmp/res.zip"
aapt2 link -I "$jar" --manifest "$tmp/AndroidManifest.xml" --min-sdk-version 31 \
    --target-sdk-version 36 --version-code 20000 --version-name 2.0.0 \
    -A "$src/assets" -o "$tmp/base.apk" "$tmp/res.zip"
javac --release 11 -cp "$jar:/work/annotation.jar" -d "$tmp/classes" \
    "$src"/java/org/gtk/android/*.java "$aux"/*.java "$aux"/player/*.java
jar cf "$tmp/classes.jar" -C "$tmp/classes" .
d8 --min-api 31 --lib "$jar" --classpath /work/annotation.jar --output "$tmp" "$tmp/classes.jar"
python3 - "$tmp" "$src" <<'PY'
from pathlib import Path
import sys, zipfile
tmp, src = map(Path, sys.argv[1:])
with zipfile.ZipFile(tmp/'base.apk', 'a', compression=zipfile.ZIP_DEFLATED) as apk:
    apk.write(tmp/'classes.dex', 'classes.dex')
    for lib in sorted((src/'jniLibs/arm64-v8a').glob('lib*.so')):
        apk.write(lib, 'lib/arm64-v8a/'+lib.name)
PY
zipalign -f -P 16 4 "$tmp/base.apk" "$tmp/aligned.apk"
key=/work/debug.keystore
if [[ ! -e $key ]]; then
    (umask 077; keytool -genkeypair -keystore "$key" -alias androiddebugkey \
        -storepass android -keypass android -keyalg RSA -keysize 3072 \
        -dname 'CN=Kitsune Android Test' -validity 3650)
fi
apk="$out/Kitsune-2.0.0-arm64-v8a.apk"
apksigner sign --ks "$key" --ks-pass pass:android --out "$apk" "$tmp/aligned.apk"
apksigner verify --verbose "$apk"
zipalign -c -P 16 4 "$apk"
sha256sum "$apk"
