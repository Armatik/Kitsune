#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
: "${ALT_PACKAGE_TOKEN:?Set a Forgejo token with write:package}"
owner=$GITHUB_REPOSITORY_OWNER
repo=${GITHUB_REPOSITORY#*/}
server=$GITHUB_SERVER_URL
registry="$server/api/packages/$owner"
auth=(--silent --show-error --user "$owner:$ALT_PACKAGE_TOKEN")

# Forgejo links all versions of a package to the same repository.
link_package() {
    local api="$server/api/v1/packages/$owner/$1/$2" status
    status=$(curl "${auth[@]}" -o /dev/null -w '%{http_code}' -X POST "$api/-/link/$repo")
    case $status in
        2??) ;;
        400|409)
            curl "${auth[@]}" --fail "$api/$3" |
                jq -e --arg repo "$GITHUB_REPOSITORY" '.repository.full_name == $repo' >/dev/null ;;
        *) echo "Cannot link $1/$2 (HTTP $status)" >&2; exit 1 ;;
    esac
}

upload() {
    local status
    status=$(curl "${auth[@]}" -o /dev/null -w '%{http_code}' --upload-file "$1" "$2")
    case $status in
        2??|409) ;; # Accept an existing file only if its bytes match.
        *) echo "Upload of $1 failed (HTTP $status)" >&2; exit 1 ;;
    esac
    curl -fsSL "${3:-$2}" | cmp - "$1"
}

if [[ $1 == alt ]]; then
    shopt -s nullglob
    rpms=(release-assets/kitsune-devel-*.x86_64.rpm)
    [[ ${#rpms[@]} == 1 ]] || { echo "Expected one x86_64 RPM" >&2; exit 1; }
    url="$registry/alt/group/kitsune-devel"
    upload "${rpms[0]}" "$url/upload" "$url.repo/x86_64/RPMS.classic/${rpms[0]##*/}"
    link_package alt kitsune-devel "$(rpm -qp --qf '%{VERSION}-%{RELEASE}' "${rpms[0]}")"
    exit 0
fi

[[ $1 == apps ]]
app=net.armatik.Kitsune
version=$VERSION
if [[ $CHANNEL == devel ]]; then
    app+=.Devel
    version="$VERSION-devel.$GITHUB_RUN_NUMBER"
else
    [[ $CHANNEL == stable && $GITHUB_REF == "refs/tags/$VERSION" ]]
fi
package=kitsune-$CHANNEL
archive="oci-archive:unsigned/$BUNDLE.oci.tar"
ref="app/$app/x86_64/$CHANNEL"
skopeo inspect --config "$archive" | jq -e --arg ref "$ref" \
    '.config.Labels["org.flatpak.ref"] == $ref' >/dev/null

(cd release-assets && sha256sum --check SHA256SUMS)
for file in "$BUNDLE.flatpak" "$BUNDLE-arm64-v8a.apk" SHA256SUMS; do
    upload "release-assets/$file" "$registry/generic/$package/$version/$file"
done
link_package generic "$package" "$version"

# A delayed tag build must not move existing Flatpak users back a version.
if [[ $CHANNEL == stable ]]; then
    latest=$(git ls-remote --refs --tags origin | sed -nE 's|^.*refs/tags/([0-9]+\.[0-9]+\.[0-9]+)$|\1|p' |
        sort -V | tail -1)
    [[ -n $latest ]]
    [[ $latest == "$VERSION" ]] || { echo "Skipping older Flatpak tag $VERSION"; exit 0; }
else
    bash build-aux/ci/check-main.sh
fi
host=${server#https://}
image=${app,,}-x86_64-$CHANNEL
credentials=$(mktemp -d)
trap 'rm -rf "$credentials"' EXIT
printf '%s' "$ALT_PACKAGE_TOKEN" | skopeo login --authfile "$credentials/auth.json" \
    --username "$owner" --password-stdin "$host"
skopeo copy --preserve-digests --dest-authfile "$credentials/auth.json" \
    "$archive" "docker://$host/${owner,,}/$image:$CHANNEL"
link_package container "$image" "$CHANNEL"

# Check the ALS index used by Flatpak, including the manifest behind the tag.
digest=$(skopeo inspect --raw "$archive" | sha256sum | cut -d' ' -f1)
curl -fsS "$registry/container/index/static?tag=$CHANNEL" |
    jq -e --arg ref "$ref" --arg digest "sha256:$digest" \
        'any(.Results[].Images[]; .Labels["org.flatpak.ref"] == $ref and .Digest == $digest)' >/dev/null
