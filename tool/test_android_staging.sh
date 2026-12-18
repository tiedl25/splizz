#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: bash tool/test_android_staging.sh <android-device-id> [--https|--offline-restart|--network-restart|--expired-session|--revoke-member]" >&2
  exit 2
fi
cd "$(dirname "${BASH_SOURCE[0]}")/.."
device="$1"
https_invitation=false
offline_restart=false
network_restart=false
expired_session=false
revoke_member=false
install_args=()
fixture_args=()
case "${2:-}" in
  "") ;;
  --https) https_invitation=true ;;
  --offline-restart)
    offline_restart=true
    # Keep the installed app and its database between instrumentation runs.
    install_args=(--no-uninstall)
    ;;
  --network-restart|--expired-session)
    network_restart=true
    if [[ "$2" == "--expired-session" ]]; then expired_session=true; fi
    install_args=(--no-uninstall)
    fixture_args=(--network-restart)
    ;;
  --revoke-member) revoke_member=true ;;
  *) echo "Unknown staging test option: $2" >&2; exit 2 ;;
esac
for name in SPLIZZ_STAGING_OWNER_EMAIL SPLIZZ_STAGING_OWNER_PASSWORD \
            SPLIZZ_STAGING_READER_EMAIL SPLIZZ_STAGING_READER_PASSWORD; do
  if [[ -z "${!name:-}" ]]; then
    echo "Missing $name. Export the two disposable dev accounts." >&2
    exit 2
  fi
done

umask 077
scratch="$(mktemp -d)"
if [[ -f android/local.properties ]]; then
  cp android/local.properties "$scratch/local.properties"
fi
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
  if [[ -f "$scratch/local.properties" ]]; then
    mv "$scratch/local.properties" android/local.properties
  fi
  rm -f "$scratch/ready"
  rmdir "$scratch"
  exit "$status"
}
trap cleanup EXIT
python3 tool/android_staging_fixture.py "$device" "$scratch/ready" "${fixture_args[@]}" &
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
run_invitation_test() {
  PATROL_ANALYTICS_ENABLED=false SPLIZZ_DEVICE_TEST=1 \
    "$patrol_bin" test --device "$device" --target patrol_test/invitation_test.dart \
    "${install_args[@]}" \
    --dart-define="SPLIZZ_ANDROID_HTTPS_INVITATION=$https_invitation" \
    --dart-define="SPLIZZ_ANDROID_OFFLINE_RESTART=$offline_restart" \
    --dart-define="SPLIZZ_ANDROID_NETWORK_RESTART=$network_restart" \
    --dart-define="SPLIZZ_ANDROID_EXPIRED_SESSION=$expired_session" \
    --dart-define="SPLIZZ_ANDROID_REVOKE_MEMBER=$revoke_member" \
    --dart-define="SPLIZZ_ANDROID_STAGING_PORT=$port" \
    --dart-define="SPLIZZ_ANDROID_STAGING_KEY=$bridge_key"
}

run_invitation_test
if [[ "$offline_restart" == true || "$network_restart" == true ]]; then
  adb -s "$device" shell am force-stop de.tmc.splizz.devicecheck
  run_invitation_test
fi
