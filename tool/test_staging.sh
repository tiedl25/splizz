#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

for name in SPLIZZ_STAGING_OWNER_EMAIL SPLIZZ_STAGING_OWNER_PASSWORD \
            SPLIZZ_STAGING_READER_EMAIL SPLIZZ_STAGING_READER_PASSWORD; do
  if [[ -z "${!name:-}" ]]; then
    echo "Missing $name. Export credentials for two disposable dev accounts." >&2
    exit 2
  fi
done
if [[ ! -f keys.env ]]; then
  echo "Missing keys.env. The staging test uses the app's Supabase and PowerSync debug endpoints." >&2
  exit 2
fi

export SPLIZZ_RUN_STAGING_TEST=1
flutter test live_test/account_sync_test.dart "$@"
