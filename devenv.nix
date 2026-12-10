{ pkgs, ... }:
{
  packages = [ pkgs.python3 ];

  tasks."factory:setup".exec = ''
    set -euo pipefail
    cd "$DEVENV_ROOT"
    source tool/ci/lib.sh
    install_flutter
    export PATH="$(flutter_sdk_dir)/bin:$PATH"
    flutter precache --web
    flutter pub get --enforce-lockfile
  '';
}
