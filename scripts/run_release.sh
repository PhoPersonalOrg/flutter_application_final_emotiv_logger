#!/usr/bin/env bash
# Build and launch in --release so iOS can be opened from the home screen
# without a debugger. Dropbox keys come from a local .env (gitignored).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ ! -f .env ]]; then
  echo "Missing .env — copy .env.example to .env and set DROPBOX_APP_KEY:" >&2
  echo "  cp .env.example .env" >&2
  exit 1
fi

# Prefer an explicit -d / --device-id so this matches the IDE device selector.
# Example: ./scripts/run_release.sh -d "Pixel 2"
has_device_flag=0
for arg in "$@"; do
  case "$arg" in
    -d|--device-id) has_device_flag=1; break ;;
  esac
done
if [[ "$has_device_flag" -eq 0 ]]; then
  echo "Note: no -d/--device-id passed; Flutter CLI will pick a default device." >&2
  echo "      Pass -d <id> to target a specific device (see: fvm flutter devices)." >&2
fi

BUILD_TIME="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
exec fvm flutter run --release \
  --dart-define-from-file=.env \
  --dart-define="BUILD_TIME=$BUILD_TIME" \
  "$@"
