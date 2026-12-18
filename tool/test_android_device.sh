#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: bash tool/test_android_device.sh <android-device-id> [--coverage] [test-target ...]" >&2
  exit 2
fi
device_id="$1"
shift
coverage_args=()
collect_device_coverage=0
if [[ "${1:-}" == --coverage ]]; then
  coverage_args=(--coverage)
  collect_device_coverage=1
  shift
fi
if [[ $# -eq 0 ]]; then
  set -- patrol_test/photo_test.dart patrol_test/camera_test.dart patrol_test/share_test.dart
fi

cd "$(dirname "${BASH_SOURCE[0]}")/.."
patrol_bin="$(command -v patrol || true)"
if [[ -z "$patrol_bin" ]]; then
  patrol_bin="${PUB_CACHE:-$HOME/.pub-cache}/bin/patrol"
fi
if [[ ! -x "$patrol_bin" ]]; then
  echo "Install the Patrol CLI with dart pub global activate patrol_cli 4.10.0." >&2
  exit 2
fi

# Flutter's Android build regenerates local.properties. Preserve developer settings.
local_properties_backup=""
created_test_env=false
cleanup() {
  if [[ -n "$local_properties_backup" ]]; then
    cp "$local_properties_backup" android/local.properties
    rm -f "$local_properties_backup"
  fi
  if [[ "$created_test_env" == true ]]; then
    rm -f keys.env
  fi
}
trap cleanup EXIT
if [[ -f android/local.properties ]]; then
  local_properties_backup="$(mktemp)"
  cp android/local.properties "$local_properties_backup"
fi
# Flutter requires this asset to exist. The offline test entry point uses no keys.
if [[ ! -e keys.env ]]; then
  (set -o noclobber; printf '# Offline Android device tests\n' > keys.env)
  created_test_env=true
fi

if [[ "$collect_device_coverage" == 1 ]]; then
  mkdir -p build/test-coverage
fi

status=0
for target in "$@"; do
  if [[ "$collect_device_coverage" == 1 ]]; then
    touch build/test-coverage/.started
  fi
  if PATROL_ANALYTICS_ENABLED=false SPLIZZ_DEVICE_TEST=1 SPLIZZ_DEVICE_COVERAGE="$collect_device_coverage" \
    "$patrol_bin" test --device "$device_id" --target "$target" "${coverage_args[@]}"; then
    if [[ "$collect_device_coverage" == 1 ]]; then
      if [[ ! coverage/patrol_lcov.info -nt build/test-coverage/.started ]]; then
        echo "Patrol did not write a fresh coverage report for $target." >&2
        status=1
        continue
      fi
      name="$(basename "$target" _test.dart)"
      cp coverage/patrol_lcov.info "build/test-coverage/android-$name.info"
    fi
  else
    status=1
  fi
done
exit "$status"
