#!/usr/bin/env bash
set -euo pipefail

cd "$DEVENV_ROOT"
tool/preview/build.sh
tool/seed_e2e_user.sh 34526
E2E_USER_ENV=test_servers/seed/e2e-user-2.env tool/seed_e2e_user.sh 34526
python3 -I tool/seed_demo_data.py --lang en http://127.0.0.1:34526
exec caddy run --config tool/preview/Caddyfile --adapter caddyfile
