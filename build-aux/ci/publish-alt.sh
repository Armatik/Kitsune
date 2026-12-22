#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
: "${ALT_PACKAGE_TOKEN:?Set a Forgejo token with write:package}"
shopt -s nullglob
rpms=(release-assets/kitsune-devel-*.x86_64.rpm)
[[ ${#rpms[@]} == 1 ]] || { echo "Expected one x86_64 RPM" >&2; exit 1; }
owner=$GITHUB_REPOSITORY_OWNER
url="$GITHUB_SERVER_URL/api/packages/$owner/alt/group/kitsune-devel"
curl --fail-with-body --silent --show-error --user "$owner:$ALT_PACKAGE_TOKEN" \
    --upload-file "${rpms[0]}" "$url/upload"
curl --fail --silent --show-error "$url.repo/x86_64/RPMS.classic/${rpms[0]##*/}" \
    | cmp - "${rpms[0]}"
