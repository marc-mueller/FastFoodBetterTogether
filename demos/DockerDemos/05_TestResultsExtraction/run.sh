#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../lib.sh"

BUILD_ID="$(date -u +%Y%m%d%H%M%S)-$$"
FINAL_IMAGE="financeservice-demo-testresultextraction"
RESULTS_DIR="$SCRIPT_DIR/TestResults/$BUILD_ID"

dockerfile="$FASTFOOD_SRC_DIR/services/finance/FinanceService/Dockerfile"
build_args=(--file "$dockerfile" --build-arg "EVIDENCE_RUN_ID=$BUILD_ID")
mkdir -p "$RESULTS_DIR"
docker buildx build "${build_args[@]}" --target test-results \
  --output "type=local,dest=$RESULTS_DIR" "$FASTFOOD_SRC_DIR"
echo "Test and coverage artifacts: $RESULTS_DIR"

docker buildx build "${build_args[@]}" --target final --load --tag "$FINAL_IMAGE" "$FASTFOOD_SRC_DIR"
smoke_finance_image "$FINAL_IMAGE"
