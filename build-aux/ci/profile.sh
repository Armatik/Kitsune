#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
version=$(sed -n "s/^ *version: '\([^']*\)',/\1/p" meson.build)
number='(0|[1-9][0-9]*)'
[[ $version =~ ^$number\.$number\.$number$ ]] || { echo "Invalid Meson version" >&2; exit 1; }
case "${GITHUB_REF:?}" in
    refs/tags/*)
        [[ $GITHUB_REF == "refs/tags/$version" ]] || {
            echo "Release tag must match Meson version $version" >&2
            exit 1
        }
        echo "CHANNEL=stable"
        echo "PROFILE=stable"
        echo "BUNDLE=Kitsune-$version"
        ;;
    *)
        echo "CHANNEL=devel"
        echo "PROFILE=development"
        echo "BUNDLE=Kitsune-Devel"
        ;;
esac
echo "VERSION=$version"
