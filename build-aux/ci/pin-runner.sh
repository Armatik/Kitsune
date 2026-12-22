#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

target=${1:?expected flatpak, rpm, android or publish}
tag=${2:?expected image tag from armatik/images}
case $target in
    android|flatpak|publish|rpm) ;;
    *) echo "Unknown runner: $target" >&2; exit 2 ;;
esac
[[ $tag =~ ^git-[0-9a-f]{12}-[0-9]+$ ]] || { echo "Invalid image tag" >&2; exit 2; }
image="altlinux.space/armatik/runner-$target"
digest=$(skopeo inspect --raw "docker://$image:$tag" | sha256sum | cut -d' ' -f1)
pin="$image@sha256:$digest"
skopeo inspect --config "docker://$pin" | jq -e '.os == "linux" and .architecture == "amd64"' >/dev/null
files=(.forgejo/workflows/packages.yml)
if [[ $target == android ]]; then files+=(build-aux/android/Dockerfile); fi
for file in "${files[@]}"; do grep -Fq "$image" "$file"; done
sed -i -E "s!$image(@sha256:[0-9a-f]{64}|:git-[0-9a-f]{12}-[0-9]+)!$pin!g" "${files[@]}"
echo "$pin"
