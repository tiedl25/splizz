#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."
environment=production
if [[ ${1:-} == --staging ]]; then
    environment=staging
    shift
fi

python3 tool/prepare_web_config.py "$environment"
exec flutter build web --release --dart-define-from-file=".dart_tool/splizz-web-$environment.json" "$@"
