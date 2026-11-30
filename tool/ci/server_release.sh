#!/usr/bin/env bash
# The weekly workflow "Vikunja server release": fails when Docker Hub has a
# newer Vikunja release than the contract tests' image in
# test_servers/docker-compose.yaml, so that CI keeps testing the latest
# release (decision log: Servers).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
python3 -I tool/ci/upstream_versions.py --server
