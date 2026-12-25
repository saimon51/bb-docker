#!/usr/bin/env bash
# Prints the bb versions to build, oldest first, as a JSON array.
#
# Every stable bb-app release on npm counts, from the version pinned in the
# Dockerfile up to npm's "latest", unless its image is already published.
# FORCE_VERSION builds exactly that version, published or not.
#
# Usage: versions-to-build.sh <image>
set -euo pipefail
image="$1"

if [[ -n "${FORCE_VERSION:-}" ]]; then
  [[ "$FORCE_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Not a stable version: $FORCE_VERSION" >&2; exit 1; }
  jq -cn --arg v "$FORCE_VERSION" '[$v]'
  exit
fi

pinned="$(sed -n 's/^ARG BB_VERSION=//p' Dockerfile)"
curl -fsS --retry 3 -H 'Accept: application/vnd.npm.install-v1+json' https://registry.npmjs.org/bb-app |
  jq -r --arg pinned "$pinned" '
    def semver: split(".") | map(tonumber);
    ."dist-tags".latest as $latest
    | .versions | keys
    | map(select(test("^[0-9]+\\.[0-9]+\\.[0-9]+$")))
    | map(select(semver >= ($pinned | semver) and semver <= ($latest | semver)))
    | sort_by(semver) | .[]' |
  while read -r version; do
    docker manifest inspect "$image:$version" >/dev/null 2>&1 || echo "$version"
  done |
  jq -cRn '[inputs]'
