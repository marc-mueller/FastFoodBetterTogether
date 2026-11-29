#!/usr/bin/env bash
# Sourced by training helpers. All context changes are confined to a temporary kubeconfig.
parse_training_target() {
  CLUSTER_NAME=fastfood-training
  KUBE_CONTEXT=''
  while (($#)); do
    case "$1" in
      --context) [[ $# -ge 2 ]] || return 2; KUBE_CONTEXT="$2"; shift 2 ;;
      --cluster) [[ $# -ge 2 ]] || return 2; CLUSTER_NAME="$2"; shift 2 ;;
      -h|--help) echo 'Usage: setup.sh|cleanup.sh|observability/setup.sh [--cluster fastfood-training] [--context kind-fastfood-training]'; exit 0 ;;
      *) echo "Unknown argument: $1" >&2; return 2 ;;
    esac
  done
  [[ "$CLUSTER_NAME" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo 'Invalid kind cluster name' >&2; return 2; }
  KUBE_CONTEXT="${KUBE_CONTEXT:-kind-$CLUSTER_NAME}"
  # An existing alias must point at the selected kind cluster. Validate before mutation.
  local configured_cluster
  configured_cluster="$(kubectl --context "$KUBE_CONTEXT" config view -o "jsonpath={.contexts[?(@.name==\"$KUBE_CONTEXT\")].context.cluster}")"
  if [[ -n "$configured_cluster" && "$configured_cluster" != "kind-$CLUSTER_NAME" ]]; then
    echo "Context $KUBE_CONTEXT targets $configured_cluster, not kind-$CLUSTER_NAME" >&2; return 2
  fi
  if [[ -z "$configured_cluster" && "$KUBE_CONTEXT" != "kind-$CLUSTER_NAME" ]]; then
    echo "Unknown context $KUBE_CONTEXT; use kind-$CLUSTER_NAME or an existing matching alias" >&2; return 2
  fi
}
prepare_training_context() {
  local allow_create="$1" config="$2" server expected_server
  TRAINING_KUBECONFIG="$(mktemp)"
  trap 'rm -f -- "$TRAINING_KUBECONFIG"' EXIT
  if kind get clusters | grep -Fxq "$CLUSTER_NAME"; then
    kind get kubeconfig --name "$CLUSTER_NAME" > "$TRAINING_KUBECONFIG"
    expected_server="$(kubectl --kubeconfig "$TRAINING_KUBECONFIG" --context "kind-$CLUSTER_NAME" config view --minify -o jsonpath='{.clusters[0].cluster.server}')"
    server="$(kubectl --context "$KUBE_CONTEXT" config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null || true)"
    [[ -z "$server" || "$server" == "$expected_server" ]] || { echo 'Context endpoint does not match the selected kind cluster' >&2; return 2; }
  elif [[ "$allow_create" == true ]]; then
    kind create cluster --name "$CLUSTER_NAME" --config "$config" --kubeconfig "$TRAINING_KUBECONFIG"
  else
    echo "kind cluster $CLUSTER_NAME does not exist" >&2; return 2
  fi
  export KUBECONFIG="$TRAINING_KUBECONFIG"
  if [[ "$KUBE_CONTEXT" != "kind-$CLUSTER_NAME" ]]; then
    kubectl --context "kind-$CLUSTER_NAME" config rename-context "kind-$CLUSTER_NAME" "$KUBE_CONTEXT" >/dev/null
  fi
  KUBE=(kubectl --context "$KUBE_CONTEXT")
  echo "Training target: cluster=$CLUSTER_NAME context=$KUBE_CONTEXT (isolated kubeconfig)"
}
