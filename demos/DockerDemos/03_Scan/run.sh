#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../lib.sh"

command -v trivy >/dev/null 2>&1 || { echo "Install Trivy before running this lab." >&2; exit 1; }
IMAGE_NAME="financeservice-demo-scan"
REPORT_DIR="$FASTFOOD_REPO_ROOT/artifacts/docker-demos/$(date -u +%Y%m%dT%H%M%SZ)-$$"

docker build --tag "$IMAGE_NAME" --file "$SCRIPT_DIR/Dockerfile" "$FASTFOOD_SRC_DIR"
scan_finance_image "$IMAGE_NAME" "$REPORT_DIR"
trivy config --severity HIGH,CRITICAL --exit-code 1 "$SCRIPT_DIR"
