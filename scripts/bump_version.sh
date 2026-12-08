#!/usr/bin/env bash
# Bump or set the marketing version in pubspec.yaml (the X.Y.Z before +N).
#
# Usage:
#   ./scripts/bump_version.sh patch          # 1.1.0+N → 1.1.1+0
#   ./scripts/bump_version.sh minor          # 1.1.0+N → 1.2.0+0
#   ./scripts/bump_version.sh major          # 1.1.0+N → 2.0.0+0
#   ./scripts/bump_version.sh 1.2.0          # set marketing version explicitly
#   ./scripts/bump_version.sh patch --keep-build   # keep existing +N
#
# Resets +build to 0 by default so Codemagic's build-number script can
# assign the next store-safe CFBundleVersion / versionCode.
#
# Does not commit; run git yourself after reviewing the change.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

usage() {
  sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

keep_build=0
mode=""
for arg in "$@"; do
  case "$arg" in
    -h|--help) usage 0 ;;
    --keep-build) keep_build=1 ;;
    major|minor|patch|[0-9]*.[0-9]*.[0-9]*)
      if [[ -n "$mode" ]]; then
        echo "ERROR: unexpected extra argument: $arg" >&2
        usage 1
      fi
      mode="$arg"
      ;;
    *)
      echo "ERROR: unknown argument: $arg" >&2
      usage 1
      ;;
  esac
done

if [[ -z "$mode" ]]; then
  echo "ERROR: pass major, minor, patch, or an explicit X.Y.Z" >&2
  usage 1
fi

pubspec_line="$(grep -E '^version:' pubspec.yaml | head -1 || true)"
if [[ -z "$pubspec_line" ]]; then
  echo "ERROR: no version: line found in pubspec.yaml" >&2
  exit 1
fi

old_name="$(
  sed -nE 's/^version:[[:space:]]*([0-9]+\.[0-9]+\.[0-9]+)\+.*/\1/p' <<<"$pubspec_line" | head -1
)"
old_build="$(
  sed -nE 's/^version:[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+\+([0-9]+).*/\1/p' <<<"$pubspec_line" | head -1
)"
if [[ -z "$old_name" || -z "$old_build" ]]; then
  echo "ERROR: could not parse version line: $pubspec_line" >&2
  echo "Expected: version: X.Y.Z+N" >&2
  exit 1
fi

IFS=. read -r major minor patch <<<"$old_name"
if ! [[ "$major" =~ ^[0-9]+$ && "$minor" =~ ^[0-9]+$ && "$patch" =~ ^[0-9]+$ ]]; then
  echo "ERROR: invalid marketing version components in $old_name" >&2
  exit 1
fi

case "$mode" in
  major) new_name="$((major + 1)).0.0" ;;
  minor) new_name="${major}.$((minor + 1)).0" ;;
  patch) new_name="${major}.${minor}.$((patch + 1))" ;;
  *)
    if [[ ! "$mode" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
      echo "ERROR: explicit version must be X.Y.Z (got: $mode)" >&2
      exit 1
    fi
    new_name="$mode"
    ;;
esac

if (( keep_build )); then
  new_build="$old_build"
else
  new_build=0
fi

if [[ "$new_name" == "$old_name" && "$new_build" == "$old_build" ]]; then
  echo "No change: already at ${old_name}+${old_build}"
  exit 0
fi

# Use a temp file (not sed -i): macOS ships BSD sed.
tmp="$(mktemp)"
sed -E "s/^version:[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+/version: ${new_name}+${new_build}/" \
  pubspec.yaml >"$tmp"
mv "$tmp" pubspec.yaml

echo "Updated pubspec.yaml version: ${old_name}+${old_build} → ${new_name}+${new_build}"
if (( ! keep_build )); then
  echo "Build number reset to +0 (Codemagic will assign the next store build)."
fi
