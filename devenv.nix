{ pkgs, ... }:
{
  packages = with pkgs; [ caddy flock jq python3 ];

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
    tool/preview/build.sh
    docker compose -f test_servers/docker-compose.yaml pull vikunja
  '';

  processes.preview-api = {
    exec = "exec tool/preview/api.sh";
    ready.http.get = { port = 34526; path = "/api/v1/info"; };
  };

  processes.web-preview = {
    exec = "exec tool/preview/serve.sh";
    ready.http.get.port = 8080;
    after = [ "devenv:processes:preview-api@ready" ];
  };
}
