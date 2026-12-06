#!/bin/bash
# Preserve the original release entry point with the common packager.
set -euo pipefail
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$repo_dir/scripts/package-release.sh" "${1:-auto}" "${2:-$repo_dir}"
