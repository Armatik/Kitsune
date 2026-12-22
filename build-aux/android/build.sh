#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
export PROFILE=${PROFILE:-stable}
case $PROFILE in
    stable|development) ;;
    *) echo "Invalid Android profile" >&2; exit 1 ;;
esac
cd /work
mkdir -p "$HOME" sdk/{platforms,build-tools} project/{build-aux,subprojects,vapi}
export ANDROID_HOME=/work/sdk ANDROID_NDK_ROOT=/work/android-ndk-r27c
export PATH="$HOME/bin:$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64/bin:$PATH"
mkdir -p "$HOME/bin"

fetch() {
    local file=$1 url=$2 hash=$3
    if [[ ! -f $file ]]; then
        curl --retry 3 -fsSL "$url" -o "$file.part"
        mv "$file.part" "$file"
    fi
    echo "$hash  $file" | sha256sum -c -
}
checkout() {
    local dir=$1 url=$2 rev=$3
    if [[ ! -d $dir/.git ]]; then
        git init -q "$dir"
        git -C "$dir" remote add origin "$url"
    fi
    if [[ $(git -C "$dir" rev-parse --verify HEAD 2>/dev/null || true) != "$rev" ]]; then
        git -C "$dir" fetch --depth 1 origin "$rev"
        git -C "$dir" checkout -q --detach "$rev"
    fi
}
emoji=https://raw.githubusercontent.com/googlefonts/noto-emoji/8998f5dd683424a73e2314a8c1f1e359c19e8742/fonts
fetch Noto-COLRv1.ttf "$emoji/Noto-COLRv1.ttf" 0ae57fe58645638523ba35f388d93739d292539a9acb84df5700c81b1e1a28d2
fetch Noto-OFL.txt "$emoji/LICENSE" 6a73f9541c2de74158c0e7cf6b0a58ef774f5a780bf191f2d7ec9cc53efe2bf2
google=https://dl.google.com/android/repository
fetch android-ndk-r27c-linux.zip "$google/android-ndk-r27c-linux.zip" 59c2f6dc96743b5daf5d1626684640b20a6bd2b1d85b13156b90333741bad5cc
fetch platform-36_r02.zip "$google/platform-36_r02.zip" 37607369a28c5b640b3a7998868d45898ebcb777565a0e85f9acf36f29631d2e
fetch build-tools_r36_linux.zip "$google/build-tools_r36_linux.zip" 5d9ac77fb6ff43d9da518a337b4fcf8f9097113df531d99ccefe80ef7ce8250b
fetch annotation.jar https://dl.google.com/dl/android/maven2/androidx/annotation/annotation/1.3.0/annotation-1.3.0.jar 97dc45afefe3a1e421da42b8b6e9f90491477c45fc6178203e3a5e8a05ee8553
for z in android-ndk-r27c-linux.zip platform-36_r02.zip build-tools_r36_linux.zip; do unzip -qn "$z"; done
ln -sfn ../../android-36 sdk/platforms/android-36
ln -sfn ../../android-16 sdk/build-tools/36.0.0
checkout pixiewood https://github.com/sp1ritCS/gtk-android-builder.git de3719725a8f6e3efe0f28203e803e7ce1904902
checkout mini-studio https://github.com/sp1ritCS/mini-studio.git 8c2901968b07245ad07c1b38270928a49a510765
checkout cassette https://altlinux.space/powertux/Cassette.git 32dc13aa9fdd4ae882aa53671da6e227803a13b3
checkout openssl https://github.com/openssl/openssl.git 938b2b47eb2a7c2d12fd0f23aa14b560249883ca
checkout libwebp https://github.com/webmproject/libwebp.git 4fa21912338357f89e4fd51cf2368325b59e9bd9
if [[ ! -f openssl/libssl.a || ! -f openssl/libcrypto.a ]]; then
    (cd openssl && ./Configure android-arm64 -D__ANDROID_API__=31 no-shared no-tests no-module -fPIC && make -j"$(nproc)" build_libs)
fi
cmake -S libwebp -B webp -G Ninja -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_ROOT/build/cmake/android.toolchain.cmake" \
    -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-31 -DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DWEBP_BUILD_ANIM_UTILS=OFF -DWEBP_BUILD_CWEBP=OFF \
    -DWEBP_BUILD_DWEBP=OFF -DWEBP_BUILD_GIF2WEBP=OFF -DWEBP_BUILD_IMG2WEBP=OFF -DWEBP_BUILD_VWEBP=OFF \
    -DWEBP_BUILD_WEBPINFO=OFF -DWEBP_BUILD_WEBPMUX=OFF
ninja -C webp webpdecoder

cp -ru /source/{src,data,po,meson.build,meson_options.txt} project/
cp -ru /source/build-aux/android project/build-aux/
cd project
aux=/work/cassette/build-aux/android
cp "$aux"/subprojects/{glib-networking,json-glib,libpsl,libsoup,nghttp2,sqlite3}.wrap subprojects/
# Avoid Pango’s full checkout of the FreeType Git history.
cp build-aux/android/freetype2.wrap subprojects/
cp "$aux"/vapi/* vapi/
ln -sfn ../openssl openssl
pw=/work/pixiewood/pixiewood
version=$(sed -n "s/^ *version: '\([^']*\)',/\1/p" meson.build)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
sed -e "s/@VERSION@/$version/g" -e "s/@PROFILE@/$PROFILE/g" \
    build-aux/android/kitsune.xml.in > build-aux/android/kitsune.xml
if [[ $PROFILE == development ]]; then
    sed -i 's|<name>Kitsune</name>|<name>Kitsune Devel</name>|' build-aux/android/kitsune.xml
fi
"$pw" prepare --release --sdk="$ANDROID_HOME" --toolchain="$ANDROID_NDK_ROOT" \
    --android-studio=/work/mini-studio build-aux/android/kitsune.xml
for patch in "$aux"/patches/gtk-android-{choreographer,system-keys}.patch "$PWD/build-aux/android/gtk-surface-lifetime.patch"; do
    git -C subprojects/gtk apply --reverse --check "$patch" 2>/dev/null || git -C subprojects/gtk apply "$patch"
done
cp "$aux/libintl/libintl.c" subprojects/proxy-libintl-0.5/
"$pw" generate
"$pw" build --skip-gradle
bash build-aux/android/package.sh
