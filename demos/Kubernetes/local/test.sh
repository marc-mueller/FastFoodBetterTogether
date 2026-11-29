#!/usr/bin/env bash
# Fast, read-only contract checks; live checks are ./local-demo verify.
set -euo pipefail
root="$(cd "$(dirname "$0")/../../.." && pwd)"; here="$root/demos/Kubernetes/local"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
for file in "$root/local-demo" "$here/run.sh" "$here/probe.sh" "$here"/lib/*.sh; do bash -n "$file"; done
if find "$here" -name '*.py' | grep -q .; then echo 'Python local scripts found' >&2; exit 1; fi
if rg -n '(^|[[:space:]])(python[0-9.]*|pip[0-9.]*)([[:space:]]|$)|ROOT.*/pipelines|pipelines/scripts' "$here" --glob '*.sh' --glob '!test.sh'; then echo 'Runtime Python/pipeline dependency found' >&2; exit 1; fi
helm lint "$here/charts/support" "$here/charts/routing" > "$work/lint.log"
helm template routes "$here/charts/routing" > "$work/routes.yaml"
yq -o=json -I=0 '.' "$work/routes.yaml" | jq -s -e '
  any(.[]; .kind=="Gateway" and all(.spec.listeners[]; .allowedRoutes.namespaces.from=="Selector")) and
  ([.[]|select(.kind=="HTTPRoute")]|length==8) and
  all(.[]|select(.kind=="HTTPRoute")|.spec.rules[].backendRefs[]?; .namespace==null) and
  all(.[]; .kind!="ReferenceGrant")' >/dev/null
# Shared application chart must retain its Redis default and opt into RabbitMQ.
for mode in redis rabbitmq; do
  helm template dapr "$root/src/chart/daprenv" --set "pubsub.type=$mode" > "$work/dapr.yaml"
  yq -o=json -I=0 '.' "$work/dapr.yaml" | jq -s -e --arg type "pubsub.$mode" 'any(.[]; .kind=="Component" and .metadata.name=="pubsub" and .spec.type==$type)' >/dev/null
done
if helm template dapr "$root/src/chart/daprenv" --set pubsub.type=unsupported > /dev/null 2>&1; then echo 'Unsupported pubsub accepted'; exit 1; fi
helm template support "$here/charts/support" > "$work/support.yaml"
yq -o=json -I=0 '.' "$work/support.yaml" | jq -s -e '
 all(.[]|select(.kind=="Deployment")|.spec.template.spec; .automountServiceAccountToken==false and all(.containers[]; .resources.requests and .resources.limits and .readinessProbe and .startupProbe)) and
 all(.[]|select(.kind=="Service"); (.spec.type//"ClusterIP")=="ClusterIP")' >/dev/null
# Guard must reject before invoking kubectl when there is no ownership record.
STATE="$work/state"; mkdir "$STATE"; OWNER=fixture; CLUSTER=fastfood-local; CONTEXT=kind-fastfood-local
source "$here/lib/common.sh"
kubectl() { echo CALLED >> "$work/unexpected"; }
if (k delete namespace fastfood) > "$work/guard.log" 2>&1; then echo 'Unowned mutation accepted'; exit 1; fi
[[ ! -f "$work/unexpected" ]]
# The wrappers always set dedicated kubeconfig and explicit context.
guard() { :; }
kubectl() { printf '%s\n' "$@" > "$work/kubectl-args"; }
k get pods
[[ "$(sed -n '1p' "$work/kubectl-args")" == --kubeconfig ]]
grep -Fxq kind-fastfood-local "$work/kubectl-args"
echo 'PASS shell syntax, no Python/pipeline runtime dependency, chart routing/resource/pubsub contracts and context ownership guards'
