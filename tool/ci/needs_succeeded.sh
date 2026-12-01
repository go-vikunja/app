#!/usr/bin/env bash
# The CI job of a required check that CI splits into jobs of its own, such
# as `checks`: it fails unless every job it needs succeeded. GitHub counts a
# skipped required check as passed, so the job runs always() and takes a
# needed job that failed, was cancelled or was skipped as a failure.
# NEEDS: the workflow's toJSON(needs).
set -euo pipefail

python3 -I -c '
import json, os, sys
needs = json.loads(os.environ.get("NEEDS") or "{}")
if not needs:
    sys.exit("error: NEEDS names no job")
results = {name: job.get("result") for name, job in needs.items()}
for name in sorted(results):
    print(name + ": " + str(results[name]))
failed = sorted(name for name, result in results.items() if result != "success")
if failed:
    sys.exit("error: " + ", ".join(failed) + " did not succeed")
'
