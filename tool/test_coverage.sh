#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: bash tool/test_coverage.sh <android-device-id>" >&2
  exit 2
fi

cd "$(dirname "${BASH_SOURCE[0]}")/.."
# The offline test entry points use no keys, but Flutter requires the asset.
if [[ ! -e keys.env ]]; then
  (set -o noclobber; printf '# Offline coverage run\n' > keys.env)
  trap 'rm -f keys.env' EXIT
fi
reports=build/test-coverage
mkdir -p "$reports"
flutter test --coverage --coverage-path="$reports/flutter.info"
bash tool/test_android_device.sh "$1" --coverage
python3 tool/merge_line_coverage.py "$reports/combined.info" \
  "$reports/flutter.info" "$reports/android-photo.info" \
  "$reports/android-camera.info" "$reports/android-share.info"
