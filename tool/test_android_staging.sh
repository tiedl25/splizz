#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 ]]; then
  echo "Usage: bash tool/test_android_staging.sh <android-device-id>" >&2
  exit 2
fi
cd "$(dirname "${BASH_SOURCE[0]}")/.."
device="$1"
for name in SPLIZZ_STAGING_OWNER_EMAIL SPLIZZ_STAGING_OWNER_PASSWORD \
            SPLIZZ_STAGING_READER_EMAIL SPLIZZ_STAGING_READER_PASSWORD; do
  if [[ -z "${!name:-}" ]]; then
    echo "Missing $name. Export the two disposable dev accounts." >&2
    exit 2
  fi
done

umask 077
scratch="$(mktemp -d)"
fixture_pid=""
port=""
reversed=false
cleanup() {
  local status=$?
  if [[ "$reversed" == true ]]; then
    adb -s "$device" reverse --remove "tcp:$port" >/dev/null 2>&1 || true
  fi
  if [[ -n "$fixture_pid" ]]; then
    kill -TERM "$fixture_pid" 2>/dev/null || true
    if ! wait "$fixture_pid"; then
      status=1
    fi
  fi
  rm -f "$scratch/ready"
  rmdir "$scratch"
  exit "$status"
}
trap cleanup EXIT
python3 tool/android_staging_fixture.py "$device" "$scratch/ready" &
fixture_pid=$!
for _ in {1..100}; do
  if [[ -s "$scratch/ready" ]]; then break; fi
  if ! kill -0 "$fixture_pid" 2>/dev/null; then exit 1; fi
  sleep .2
done
read -r port bridge_key < "$scratch/ready"
adb -s "$device" reverse --no-rebind "tcp:$port" "tcp:$port"
reversed=true

patrol_bin="$(command -v patrol || true)"
patrol_bin="${patrol_bin:-${PUB_CACHE:-$HOME/.pub-cache}/bin/patrol}"
PATROL_ANALYTICS_ENABLED=false SPLIZZ_DEVICE_TEST=1 \
  "$patrol_bin" test --device "$device" --target patrol_test/invitation_test.dart \
  --dart-define="SPLIZZ_ANDROID_STAGING_PORT=$port" \
  --dart-define="SPLIZZ_ANDROID_STAGING_KEY=$bridge_key"
