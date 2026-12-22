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
package=net.armatik.kitsune
app=net.armatik.Kitsune
version=$(python3 -c 'import json; print(json.load(open(".pixiewood/bin-aarch64/meson-info/intro-projectinfo.json"))["version"])')
IFS=. read -r major minor patch <<< "$version"
(( minor < 100 && patch < 100 ))
code=$((major * 10000 + minor * 100 + patch))
bundle=Kitsune-$version
if [[ ${PROFILE:-stable} == development ]]; then
    package+=.devel
    app+=.Devel
    bundle=Kitsune-Devel
    code=${GITHUB_RUN_NUMBER:-$code}
    version+=-devel.$code
fi
[[ $code =~ ^[1-9][0-9]*$ ]] && (( code <= 2100000000 )) || exit 1
schemas=.pixiewood/root/share/glib-2.0/schemas
rm -f "$schemas"/net.armatik.Kitsune*.gschema.xml
cp ".pixiewood/bin-aarch64/data/$app.gschema.xml" .pixiewood/root/share/glib-2.0/schemas/
glib-compile-schemas --strict --targetdir="$assets/share/glib-2.0/schemas" .pixiewood/root/share/glib-2.0/schemas
cp .pixiewood/bin-aarch64/po/ru/LC_MESSAGES/kitsune.mo \
    .pixiewood/bin-aarch64/subprojects/gtk/po/ru/LC_MESSAGES/gtk40.mo \
    .pixiewood/bin-aarch64/subprojects/libadwaita/po/ru/LC_MESSAGES/libadwaita.mo \
    "$assets/share/locale/ru/LC_MESSAGES/"
/work/android-ndk-r27c/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip --strip-unneeded -o .pixiewood/root/lib/arm64-v8a/libwebpdecoder.so /work/webp/libwebpdecoder.so

# Avoid clipping Android bitmap strikes at fractional GTK scales.
mkdir -p "$assets/etc/fonts/emoji"
cp /work/Noto-COLRv1.ttf /work/Noto-OFL.txt "$assets/etc/fonts/emoji/"
sed '/<dir>\/system\/fonts\//i\  <dir prefix="relative">emoji</dir>\n  <selectfont><rejectfont><glob>/system/fonts/NotoColorEmoji*.ttf</glob></rejectfont></selectfont>' \
    .pixiewood/root/etc/fonts/fonts.conf > "$assets/etc/fonts/fonts.conf"

# Rasterize symbolic icons on the host. Android GTK lacks the desktop SVG loader.
dest="$PWD/$assets/share/icons/Adwaita"
(
mkdir -p "$dest/symbolic/actions"
cd "$dest/symbolic/actions"
find /usr/share/icons/Adwaita/symbolic /work/project/data/icons/hicolor/scalable/actions -name '*.svg' -print0 | xargs -0 -P 8 -I{} gtk4-encode-symbolic-svg '{}' 64x64
cat > "$dest/index.theme" <<'END'
[Icon Theme]
Name=Adwaita
Directories=symbolic/actions,scalable/apps
Inherits=hicolor

[scalable/apps]
Size=128
MinSize=16
MaxSize=512
Type=Scalable
Context=Applications

[symbolic/actions]
Size=16
MinSize=8
MaxSize=512
Type=Scalable
Context=Actions
END
)
mkdir -p "$dest/scalable/apps"
rm -f "$dest/scalable/apps"/net.armatik.Kitsune{,.Devel}.png
python3 - "$dest/scalable/apps/$app.png" <<'PY'
import gi
import sys
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf

svg = "data/icons/hicolor/scalable/apps/net.armatik.Kitsune.svg"
icon = GdkPixbuf.Pixbuf.new_from_file_at_scale(svg, 512, 512, True)
icon.savev(sys.argv[1], "png", [], [])
PY
# GTK only replaces unpacked resources on upgrade if this fingerprint changes.
head -c 128 /dev/urandom > "$assets/afpr"
mkdir -p "$out"
tmp=$(mktemp -d "$out/tmp.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
sed -e "s/<manifest /<manifest package=\"$package\" /" \
    -e 's/org.gtk.android.RuntimeApplication/net.armatik.kitsune.KitsuneApplication/' \
    -e 's/android:allowBackup="true"/android:allowBackup="false" android:extractNativeLibs="true" android:usesCleartextTraffic="false"/' \
    -e '/<application /i\  <uses-permission android:name="android.permission.INTERNET"/>' \
    -e '/<application /i\  <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>' \
    "$src/AndroidManifest.xml" > "$tmp/AndroidManifest.xml"

# No Gradle merger. ExoPlayer is the only runtime AAR with resources.
mkdir -p /work/media3 "$tmp/libs"
while read -r hash path; do
    repo=https://dl.google.com/dl/android/maven2
    if [[ $path == com/* ]]; then repo=https://repo.maven.apache.org/maven2; fi
    name=${path##*/}
    file=/work/media3/$name
    if [[ ! -f $file ]]; then
        curl --retry 3 -fsSL "$repo/$path" -o "$tmp/$name"
        echo "$hash  $tmp/$name" | sha256sum -c -
        mv "$tmp/$name" "$file"
    fi
    echo "$hash  $file" | sha256sum -c -
    case $name in
        *.aar) unzip -p "$file" classes.jar > "$tmp/libs/${name%.aar}.jar" ;;
        *.jar) cp "$file" "$tmp/libs/" ;;
    esac
    if [[ $name == media3-exoplayer-[0-9]*.aar ]]; then
        unzip -q "$file" 'res/*' -d "$tmp/exoplayer"
    fi
done < "$aux/media3.lock"

aapt2 compile --dir "$src/res" -o "$tmp/res.zip"
aapt2 compile --dir "$tmp/exoplayer/res" -o "$tmp/exoplayer.zip"
aapt2 link -I "$jar" --manifest "$tmp/AndroidManifest.xml" --min-sdk-version 31 \
    --target-sdk-version 36 --version-code "$code" --version-name "$version" \
    --java "$tmp/gen" --extra-packages androidx.media3.exoplayer \
    -A "$src/assets" -o "$tmp/base.apk" "$tmp/res.zip" "$tmp/exoplayer.zip"
javac --release 11 -cp "$jar:/work/annotation.jar:$tmp/libs/*" -d "$tmp/classes" \
    "$tmp/gen/androidx/media3/exoplayer/R.java" \
    "$src"/java/org/gtk/android/*.java "$aux"/*.java "$aux"/player/VideoLayer.java
jar cf "$tmp/classes.jar" -C "$tmp/classes" .
d8 --min-api 31 --lib "$jar" --classpath /work/annotation.jar --output "$tmp" \
    "$tmp/classes.jar" "$tmp"/libs/*.jar
python3 - "$tmp" "$src" <<'PY'
from pathlib import Path
import sys, zipfile
tmp, src = map(Path, sys.argv[1:])
with zipfile.ZipFile(tmp/'base.apk', 'a', compression=zipfile.ZIP_DEFLATED) as apk:
    for dex in sorted(tmp.glob('classes*.dex')):
        apk.write(dex, dex.name)
    for lib in sorted((src/'jniLibs/arm64-v8a').glob('lib*.so')):
        apk.write(lib, 'lib/arm64-v8a/'+lib.name)
PY
zipalign -f -P 16 4 "$tmp/base.apk" "$tmp/aligned.apk"
apk="$out/$bundle-arm64-v8a.apk"
zipalign -c -P 16 4 "$tmp/aligned.apk"
aapt2 dump badging "$tmp/aligned.apk" > "$tmp/badging"
grep -F "package: name='$package' versionCode='$code' versionName='$version'" "$tmp/badging"
unzip -tq "$tmp/aligned.apk" lib/arm64-v8a/libkitsune.so \
    "assets/share/icons/Adwaita/scalable/apps/$app.png"
if [[ ${ANDROID_UNSIGNED:-0} == 1 ]]; then
    cp "$tmp/aligned.apk" "${apk%.apk}-unsigned.apk"
    exit 0
fi
key=/work/debug.keystore
if [[ ! -e $key ]]; then
    (umask 077; keytool -genkeypair -keystore "$key" -alias androiddebugkey \
        -storepass android -keypass android -keyalg RSA -keysize 3072 \
        -dname 'CN=Kitsune Android Test' -validity 3650)
fi
apksigner sign --ks "$key" --ks-pass pass:android --out "$apk" "$tmp/aligned.apk"
apksigner verify --verbose "$apk"
zipalign -c -P 16 4 "$apk"
sha256sum "$apk"
