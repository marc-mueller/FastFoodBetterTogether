#!/usr/bin/env bash
# Run from any directory. Use a Python environment with pipelines/scripts/requirements.txt.
set -euo pipefail
repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$repo_root"
"${PYTHON:-python3}" -m unittest discover -s tests/delivery -p 'test_github*.py' -v
