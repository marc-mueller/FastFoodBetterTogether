#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/../../.." && pwd)"
source "$SCRIPT_DIR/../context.sh"
parse_training_target "$@"
prepare_training_context false "$SCRIPT_DIR/../kind-config.yaml"
KUBE+=(--namespace fastfood-training)
"${KUBE[@]}" get namespace fastfood-training >/dev/null
"${KUBE[@]}" create configmap tempo-config \
  --from-file=tempo.yaml="$REPO_ROOT/infrastructure-dev/tempo/tempo.yaml" \
  --dry-run=client -o yaml | "${KUBE[@]}" apply -f -
"${KUBE[@]}" create configmap otel-collector-config \
  --from-file=config.yaml="$SCRIPT_DIR/collector.yaml" \
  --dry-run=client -o yaml | "${KUBE[@]}" apply -f -
"${KUBE[@]}" create configmap grafana-datasources \
  --from-file=tempo.yaml="$SCRIPT_DIR/grafana-datasources.yaml" \
  --dry-run=client -o yaml | "${KUBE[@]}" apply -f -
"${KUBE[@]}" apply -f "$SCRIPT_DIR/workloads.yaml"
for deployment in tempo otel-collector grafana; do
  "${KUBE[@]}" rollout status "deployment/$deployment" --timeout=5m
done
case "$(helm version --short)" in
  v3.*) HELM_WAIT=(--atomic --wait) ;;
  v4.*) HELM_WAIT=(--rollback-on-failure --wait=legacy) ;;
  *) echo 'This exercise requires Helm 3 or 4.' >&2; exit 1 ;;
esac
helm upgrade financeservice "$REPO_ROOT/src/services/finance/FinanceService/chart/financeservice" \
  --kube-context "$KUBE_CONTEXT" --namespace fastfood-training \
  --values "$SCRIPT_DIR/../values.training.yaml" \
  --values "$SCRIPT_DIR/values.training.yaml" "${HELM_WAIT[@]}" --timeout 5m
