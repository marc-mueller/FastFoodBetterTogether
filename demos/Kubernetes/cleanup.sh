#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/context.sh"
parse_training_target "$@"
prepare_training_context false "$SCRIPT_DIR/kind-config.yaml"
kind delete cluster --name "$CLUSTER_NAME" --kubeconfig "$TRAINING_KUBECONFIG"
