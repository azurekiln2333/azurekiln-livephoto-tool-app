#!/usr/bin/env bash
# Report whether pubspec.yaml's Dart SDK constraint allows a given Dart version.
#
# Usage: bash tool/ci/ohos_dart_constraint.sh <pubspec.yaml> <dart-version>
#
# Exit 0 when the constraint allows the version, 3 when it does not, 1 on a
# malformed input. A caret constraint (^X.Y.Z) means >=X.Y.Z <(X+1).0.0, which
# is the whole range this project uses. Nothing is installed or resolved.
set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "::error::usage: ohos_dart_constraint.sh <pubspec.yaml> <dart-version>"
  exit 1
fi

pubspec="$1"
dart_version="$2"

if [ ! -r "$pubspec" ]; then
  echo "::error::Cannot read $pubspec"
  exit 1
fi

constraint="$(sed -n 's/^[[:space:]]*sdk:[[:space:]]*\(.*\)$/\1/p' "$pubspec" | sed -n '1p' | tr -d "\"'" | tr -d '[:space:]')"

if [ -z "$constraint" ]; then
  # A pubspec without an sdk line is not a Dart package. Fail loudly instead of
  # guessing a range that would hide the real problem.
  echo "::error::$pubspec declares no environment sdk constraint"
  exit 1
fi

# Compare dotted numeric versions. The prerelease and build suffixes are dropped
# because the constraint bounds in this project are release versions.
compare() {
  local a="$1" b="$2"
  local -a left right
  IFS=. read -r -a left <<< "${a%%[+-]*}"
  IFS=. read -r -a right <<< "${b%%[+-]*}"
  local index value lhs rhs
  for index in 0 1 2; do
    value="${left[$index]:-0}"
    lhs="${value//[!0-9]/}"
    value="${right[$index]:-0}"
    rhs="${value//[!0-9]/}"
    lhs="${lhs:-0}"
    rhs="${rhs:-0}"
    if [ "$((10#$lhs))" -gt "$((10#$rhs))" ]; then
      echo 1
      return
    fi
    if [ "$((10#$lhs))" -lt "$((10#$rhs))" ]; then
      echo -1
      return
    fi
  done
  echo 0
}

# The caret form is the project's only form; anything else needs a reviewer.
if ! printf '%s' "$constraint" | grep -Eq '^\^[0-9]+\.[0-9]+\.[0-9]+$'; then
  echo "::error::$pubspec uses the constraint '$constraint'; only a caret x.y.z constraint is supported"
  exit 1
fi

lower="${constraint#^}"
major="${lower%%.*}"
upper="$((major + 1)).0.0"

if [ "$(compare "$dart_version" "$lower")" -lt 0 ]; then
  printf '%s\ndart_ok=0\nreason=%s requires Dart >=%s, selected Dart %s\n' "$constraint" "$pubspec" "$lower" "$dart_version"
  exit 3
fi
if [ "$(compare "$dart_version" "$upper")" -ge 0 ]; then
  printf '%s\ndart_ok=0\nreason=%s requires Dart ^%s, selected Dart %s\n' "$constraint" "$pubspec" "$lower" "$dart_version"
  exit 3
fi

printf '%s\ndart_ok=1\nreason=%s allows Dart %s\n' "$constraint" "$pubspec" "$dart_version"
