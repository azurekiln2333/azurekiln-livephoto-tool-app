#!/usr/bin/env bash
# Install the pinned HarmonyOS Flutter fork and verify the exact framework commit.
#
# Usage: bash tool/ci/ohos_flutter.sh <target-directory> <fork-tag> <commit>
#
# The fork lives on gitcode.com. A shallow clone of the tag is followed by a
# commit check, because a tag can be moved upstream. The tag is kept locally so
# `flutter --version` reports the fork version instead of a bare hash.
set -euo pipefail

OHOS_REPOSITORY="https://gitcode.com/openharmony-tpc/flutter_flutter.git"

if [ "$#" -ne 3 ]; then
  echo "::error::usage: ohos_flutter.sh <target-directory> <fork-tag> <commit>"
  exit 2
fi

target="$1"
version="$2"
commit="$3"

if ! printf '%s' "$commit" | grep -Eq '^[0-9a-f]{40}$'; then
  echo "::error::The expected commit must be a full lowercase SHA: '$commit'"
  exit 1
fi

installed_commit() {
  git -C "$target" rev-parse HEAD 2>/dev/null || true
}

if [ -x "$target/bin/flutter" ] && [ "$(installed_commit)" = "$commit" ]; then
  echo "Flutter OHOS fork already present at $commit"
else
  cloned=0
  for attempt in 1 2 3; do
    rm -rf "$target"
    if git clone --depth 1 --branch "$version" "$OHOS_REPOSITORY" "$target"; then
      cloned=1
      break
    fi
    echo "::warning::Flutter OHOS fork clone attempt $attempt failed"
    sleep $((attempt * 15))
  done
  if [ "$cloned" -ne 1 ]; then
    echo "::error::Could not clone $OHOS_REPOSITORY at $version"
    exit 1
  fi
fi

actual="$(installed_commit)"
if [ "$actual" != "$commit" ]; then
  echo "::error::Flutter OHOS fork commit is '$actual', expected $commit for $version"
  exit 1
fi

# The flutter tool derives its version from the tag, so the shallow clone keeps it.
if ! git -C "$target" describe --tags --exact-match >/dev/null 2>&1; then
  git -C "$target" fetch --depth 1 origin "refs/tags/$version:refs/tags/$version"
fi

echo "Flutter OHOS fork $version ($actual) ready in $target"

