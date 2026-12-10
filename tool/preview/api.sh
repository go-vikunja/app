#!/usr/bin/env bash
set -euo pipefail

cd "$DEVENV_ROOT"
PREVIEW_ORIGIN=http://localhost:8080
if [[ -n ${ZWEIG_PREVIEW_URL_TEMPLATE:-} ]]; then
  PREVIEW_ORIGIN=$(zweig-preview-url 8080)
fi
PREVIEW_UID=$(id -u)
PREVIEW_GID=$(id -g)
export PREVIEW_ORIGIN PREVIEW_UID PREVIEW_GID
mkdir -p "$DEVENV_STATE/preview-api"
exec docker compose -p vikunja-preview -f test_servers/docker-compose.yaml \
  -f tool/preview/compose.yaml up vikunja
