#!/usr/bin/env bash
# Print the app version declared by pubspec.yaml, for OHOS artifact names.
#
# Usage: bash tool/ci/ohos_build_version.sh [pubspec.yaml]
#
# The OHOS Flutter fork names no version in its HAP output, so the artifact
# name and the HAP inside it must read the same source. Reads the "version:"
# line only; never resolves dependencies and never writes anything.
set -euo pipefail

pubspec="${1:-pubspec.yaml}"

if [ ! -r "$pubspec" ]; then
  echo "::error::Cannot read $pubspec"
  exit 1
fi

# `version: 1.0.0+1` -> 1.0.0. The build number is not part of an artifact name.
version="$(sed -n 's/^version:[[:space:]]*\([^[:space:]#]*\).*/\1/p' "$pubspec" | sed -n '1p')"

if [ -z "$version" ]; then
  echo "::error::$pubspec declares no version: line"
  exit 1
fi

name="${version%%+*}"
if ! printf '%s' "$name" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$'; then
  echo "::error::$pubspec version '$version' does not start with a numeric x.y.z name"
  exit 1
fi

printf '%s\n' "$name"
