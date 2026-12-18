{ pkgs, ... }:
let
  flutterEnv = ''
    source "$DEVENV_ROOT/tool/ci/lib.sh"
    export PATH="$(flutter_sdk_dir)/bin:$PATH"
  '';
in
{
  packages = with pkgs; [ flock jq python3 ];

  enterShell = flutterEnv;

  tasks."factory:setup".exec = ''
    set -euo pipefail
    cd "$DEVENV_ROOT"
    ${flutterEnv}
    install_flutter
    flutter precache --web
    tool/preview/prepare.sh
    docker compose -f test_servers/docker-compose.yaml pull preview
  '';

  processes.preview-api = {
    exec = ''
      set -eu
      export PREVIEW_USER_ID="$(id -u):$(id -g)"
      if [[ -n ''${ZWEIG_PREVIEW_URL_TEMPLATE:-} ]]; then
        PREVIEW_ORIGIN=$(zweig-preview-url 8080)
        export PREVIEW_ORIGIN
      fi
      mkdir -p "$DEVENV_STATE/preview-api"
      exec docker compose -p vikunja-preview -f test_servers/docker-compose.yaml up preview
    '';
    ready.http.get = { port = 34526; path = "/api/v1/info"; };
  };

  processes.web-preview = {
    exec = ''
      set -eu
      ${flutterEnv}
      for user in test_servers/seed/e2e-user{,-2}.env; do
        E2E_USER_ENV="$user" tool/seed_e2e_user.sh 34526
      done
      seeded="$DEVENV_STATE/preview-api/.demo-seeded"
      if [[ ! -e "$seeded" ]]; then
        if python3 -I tool/seed_demo_data.py --lang en http://127.0.0.1:34526; then
          touch "$seeded"
        else
          echo "Demo data setup was incomplete. Starting the preview with the existing data." >&2
        fi
      fi
      tool/preview/prepare.sh
      cd app
      exec dart ../tool/preview/hot_reload.dart run -d web-server --debug --machine --no-dds --no-devtools \
        --web-hostname=127.0.0.1 --web-port=8080 --no-pub --no-web-resources-cdn \
        --target lib/bootstrap/main_preview.dart --dart-define=VIKUNJA_WEB_PREVIEW=true \
        --dart-define-from-file=../test_servers/seed/e2e-user.env
    '';
    ready.http.get.port = 8080;
    after = [ "devenv:processes:preview-api@ready" ];
  };
}
