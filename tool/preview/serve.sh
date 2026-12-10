#!/usr/bin/env bash
set -euo pipefail

cd "$DEVENV_ROOT"
tool/seed_e2e_user.sh 34526
E2E_USER_ENV=test_servers/seed/e2e-user-2.env tool/seed_e2e_user.sh 34526
python3 -I tool/seed_demo_data.py --lang en http://127.0.0.1:34526
tool/preview/prepare.sh
source tool/ci/lib.sh
source test_servers/seed/e2e-user.env
export PATH="$(flutter_sdk_dir)/bin:$PATH"
cd app
exec dart ../tool/preview/hot_reload.dart run -d web-server --debug --machine --no-dds --no-devtools \
  --web-hostname=127.0.0.1 --web-port=8080 --no-pub --no-web-resources-cdn \
  --target lib/main_preview.dart --dart-define=VIKUNJA_WEB_PREVIEW=true \
  --dart-define="PREVIEW_USER=$E2E_USERNAME" --dart-define="PREVIEW_PASSWORD=$E2E_PASSWORD"
