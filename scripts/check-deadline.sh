#!/bin/bash
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/private/tmp}/afm-deadline.XXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
swiftc -module-cache-path "$scratch/cache" -parse-as-library \
  "$repo_dir/afm-cli/GenerationDeadline.swift" "$repo_dir/afm-cli/GenerationFailure.swift" \
  "$repo_dir/scripts/DeadlineHarness.swift" -o "$scratch/harness"
# The outer watchdog independently verifies actual process termination, not task completion.
python3 - "$scratch/harness" <<'PY'
import subprocess, sys, time
started = time.monotonic()
result = subprocess.run([sys.argv[1]], capture_output=True, timeout=2)
elapsed = time.monotonic() - started
assert result.returncode == 124, result
assert result.stdout == b'', result.stdout
print(f'PASS: uncooperative backend exited 124 in {elapsed:.3f}s with empty stdout')
PY
