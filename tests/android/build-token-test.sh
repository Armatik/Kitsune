#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Run in the Android build container after a regular build.
set -euo pipefail
cd /work/project
src=src/vala/application.vala
aux=build-aux/android
out=.pixiewood/vault-test
mkdir -p "$out"
# Keep the normal package and staging library untouched. Recompile the
# original entry point on the next ninja invocation, even after a failure.
trap 'cp /source/src/vala/application.vala "$src"' EXIT
cp /source/tests/android/token-store.vala "$src"
ninja -C .pixiewood/bin-aarch64 -j8 src/vala/libkitsune.so
/work/android-ndk-r27c/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip --strip-unneeded \
    -o "$out/libkitsune.so" .pixiewood/bin-aarch64/src/vala/libkitsune.so
sed -e 's|^out=.*|out=.pixiewood/vault-test|' \
    -e 's/package="net.armatik.kitsune"/package="net.armatik.kitsune.vaulttest"/' \
    -e '/^        apk.write(lib,/i\        if lib.name == "libkitsune.so": lib = tmp.parent / lib.name' \
    "$aux/package.sh" > "$out/package.sh"
grep -q 'package="net.armatik.kitsune.vaulttest"' "$out/package.sh"
bash "$out/package.sh"
