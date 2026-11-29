#!/usr/bin/env bash
set -euo pipefail
umask 077
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
STATE="$ROOT/.local-demo"
export PATH="$STATE/bin:$PATH" KIND_EXPERIMENTAL_PROVIDER=docker
export KUBECONFIG="$STATE/kubeconfig"
unset KUBERNETES_MASTER || :
mkdir -p "$STATE"; chmod 700 "$STATE"
COMMAND="${1:-help}"; [[ $# == 0 ]] || shift
OFFLINE=false SERVICE=all CACHE=registry CONFIRM='' SKIP_APPLICATION=false
source "$HERE/lib/common.sh"
source "$HERE/lib/cluster.sh"
source "$HERE/lib/delivery.sh"
source "$HERE/lib/verify.sh"
if [[ "$COMMAND" == help || "$COMMAND" == --help ]]; then
  cat <<'HELP'
Usage: ./local-demo COMMAND [options]
  tools doctor prepare certs hosts up build deploy verify status down
  diagnostics reset-data destroy-cluster remove-registry builder-reset
  cache-demo cache-purge seal-offline offline-check offline-rehearsal offline-unblock
  sign-fixture signature-test
Options:
  --profile full|three-node  --database in-memory|external|sql-container|sql-kubernetes
  --http-port 80 --https-port 443 --registry-port 5001 --domain fastfood.test
  --service all|<src/build/images.json name> --cache off|read|read-write|registry
  --cache-repository cache --pubsub redis|rabbitmq --rabbitmq-ui
  --signature-verification off|required --offline --skip-application
  --confirm <exact resource name>  (explicit destructive operations only)
See demos/Kubernetes/local/README.md. No command edits hosts or installs CA trust.
HELP
  exit 0
fi
command -v jq >/dev/null || fail 'Install jq first'
# Lock before touching shared proposed configuration or ownership state.
if ! mkdir "$STATE/command.lock" 2>/dev/null; then fail "Another local-demo command owns .local-demo/command.lock (PID $(cat "$STATE/command.lock/pid" 2>/dev/null)). Inspect before removing a stale lock."; fi
printf '%s\n' "$$" > "$STATE/command.lock/pid"
cleanup() { rm -f "$STATE/command.lock/pid"; rmdir "$STATE/command.lock" 2>/dev/null || :; }
trap cleanup EXIT
trap 'note "Interrupted; state and evidence retained."; exit 130' INT TERM
[[ -f "$STATE/config.json" ]] || cp "$HERE/defaults.json" "$STATE/config.json"
jq -s '.[0]*.[1]' "$HERE/defaults.json" "$STATE/config.json" > "$STATE/proposed.json"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --offline) OFFLINE=true; shift;;
    --skip-application) SKIP_APPLICATION=true; shift;;
    --rabbitmq-ui) json_edit "$STATE/proposed.json" '.rabbitmq_ui=true'; shift;;
    --service) SERVICE="$2"; shift 2;;
    --cache) CACHE="$2"; shift 2;;
    --confirm) CONFIRM="$2"; shift 2;;
    --cluster|--profile|--database|--domain|--pubsub|--signature-verification|--cache-repository)
      key="${1#--}"; key="${key//-/_}"; json_edit "$STATE/proposed.json" --arg k "$key" --arg v "$2" '.[$k]=$v'; shift 2;;
    --http-port|--https-port|--registry-port)
      key="${1#--}"; key="${key//-/_}"; [[ "$2" =~ ^[0-9]+$ ]] || fail 'Port must be numeric'; json_edit "$STATE/proposed.json" --arg k "$key" --argjson v "$2" '.[$k]=$v'; shift 2;;
    *) fail "Unknown option: $1";;
  esac
done
jq -e '(.cluster|test("^fastfood-local(-[a-z0-9-]+)?$")) and (.domain|test("^[a-z0-9]+([.-][a-z0-9]+)*\\.test$")) and (.profile=="full" or .profile=="three-node")' "$STATE/proposed.json" >/dev/null || fail 'Invalid demo cluster/domain/profile'
jq -e '(.database|IN("in-memory","external","sql-container","sql-kubernetes")) and (.pubsub|IN("redis","rabbitmq")) and (.signature_verification|IN("off","required")) and (.cache_repository|test("^cache([/-][a-z0-9-]+)*$")) and ([.http_port,.https_port,.registry_port]|length == (unique|length)) and all([.http_port,.https_port,.registry_port][]; .>=1 and .<=65535)' "$STATE/proposed.json" >/dev/null || fail 'Invalid mode, cache repository or port configuration'
CLUSTER="$(jq -r .cluster "$STATE/proposed.json")"; CONTEXT="kind-$CLUSTER"
DOMAIN="$(jq -r .domain "$STATE/proposed.json")"; DATABASE="$(jq -r .database "$STATE/proposed.json")"
PROFILE="$(jq -r .profile "$STATE/proposed.json")"; HTTP_PORT="$(jq -r .http_port "$STATE/proposed.json")"; HTTPS_PORT="$(jq -r .https_port "$STATE/proposed.json")"
REGISTRY_PORT="$(jq -r .registry_port "$STATE/proposed.json")"; REGISTRY="127.0.0.1:$REGISTRY_PORT"; REGISTRY_NAME="$CLUSTER-registry"
RABBITMQ_UI="$(jq -r .rabbitmq_ui "$STATE/proposed.json")"; VERIFY_MODE="$(jq -r .signature_verification "$STATE/proposed.json")"
BUILD_NETWORK="$CLUSTER-build"; BUILDER="$CLUSTER-builder"; LABEL=dev.fastfood.local.owner
[[ -f "$STATE/owner.json" ]] || jq -n --arg id "$(openssl rand -hex 16)" --arg cluster "$CLUSTER" '{id:$id,cluster:$cluster}' > "$STATE/owner.json"
OWNER="$(jq -r .id "$STATE/owner.json")"
[[ "$(jq -r .cluster "$STATE/owner.json")" == "$CLUSTER" ]] || fail 'State belongs to another cluster; do not rename live resources'
case "$CACHE" in off|read|read-write|registry) :;; *) fail 'Invalid cache mode';; esac
[[ "$SERVICE" == all ]] || jq -e --arg s "$SERVICE" 'has($s)' "$ROOT/src/build/images.json" >/dev/null || fail 'Unknown service'
case "$COMMAND" in
  tools) tools_setup;; doctor) doctor;; prepare) prepare;; certs) certs;; hosts) hosts;; up) up;;
  build) build;; deploy) deploy;; verify) verify;; status) status;; down) down;; diagnostics) diagnostics;;
  destroy-cluster) destroy_cluster;; reset-data) reset_data;; remove-registry) remove_registry;;
  builder-reset) builder_reset;; cache-demo) cache_demo;; cache-purge) cache_purge;;
  seal-offline) seal_offline;; offline-check) offline_check;; offline-rehearsal) offline_rehearsal;; offline-unblock) builder_unblock; offline_unblock;;
  sign-fixture) sign_fixture;; signature-test) signature_test;; *) fail "Unknown command: $COMMAND";;
esac
