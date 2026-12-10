{ pkgs, ... }:
{
  packages = with pkgs; [ flock jq python3 ];

  enterShell = ''
    source "$DEVENV_ROOT/tool/ci/lib.sh"
    export PATH="$(flutter_sdk_dir)/bin:$PATH"
  '';

  tasks."factory:setup".exec = ''
    set -euo pipefail
    cd "$DEVENV_ROOT"
    source tool/ci/lib.sh
    install_flutter
    "$(flutter_sdk_dir)/bin/flutter" precache --web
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
    exec = "exec tool/preview/serve.sh";
    ready.http.get.port = 8080;
    after = [ "devenv:processes:preview-api@ready" ];
  };
}
