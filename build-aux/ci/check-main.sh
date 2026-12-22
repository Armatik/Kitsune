#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
head=$(git ls-remote --exit-code origin refs/heads/main | cut -f1)
[[ $head == "$GITHUB_SHA" ]] || { echo "main has advanced, refusing stale publication" >&2; exit 1; }
