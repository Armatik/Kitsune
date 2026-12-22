#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Run as root inside a disposable ALT Sisyphus container with current apt lists.
set -euo pipefail

run=${1:?expected numeric build ID}
out=${2:?expected output directory}
[[ $run =~ ^[0-9]+$ ]]
version=$(sed -n "s/^ *version: '\([0-9.]*\)',/\1/p" meson.build)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
template=build-aux/alt/kitsune-devel.spec.in
sed -nE 's/^BuildRequires(\(pre\))?: //p' "$template" |
    xargs apt-get install -y rpm-build shadow-utils util-linux

id kitbuilder >/dev/null 2>&1 || useradd -m kitbuilder
top=/home/kitbuilder/RPM
install -d -o kitbuilder "$top" "$top/SOURCES"
name=kitsune-devel-$version
git -c safe.directory="$PWD" archive --prefix="$name/" HEAD > "$top/SOURCES/$name.tar"
sed -e "s/@VERSION@/$version/g" -e "s/@RUN@/$run/g" "$template" > "$top/kitsune-devel.spec"
runuser -u kitbuilder -- bash -c 'cd "$HOME" && rpmbuild -ba RPM/kitsune-devel.spec'
mkdir -p "$out"
cp "$top/RPMS/x86_64/$name"-*.x86_64.rpm "$top/SRPMS/$name"-*.src.rpm "$out/"
