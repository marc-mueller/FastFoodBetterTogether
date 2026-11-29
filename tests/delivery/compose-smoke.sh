#!/usr/bin/env bash
# Direct configuration validation plus an isolated Finance in-memory smoke test.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
work="$(mktemp -d)"; project="ff-smoke-$(date +%s)-$RANDOM"
cleanup() { docker compose -p "$project" -f "$work/compose.json" down --remove-orphans >/dev/null 2>&1 || true; rm -rf -- "$work"; }
trap cleanup EXIT
docker compose -f "$root/src/docker-compose.yml" config --quiet
python3 - "$root" "$work/compose.json" <<'PY'
import json,sys
root,target=sys.argv[1:]
config={'services':{'finance':{'build':{'context':root+'/src','dockerfile':'services/finance/FinanceService/Dockerfile'},'ports':['127.0.0.1::8080'],
 'environment':{'FeatureManagement__UseInMemoryDatabase':'true','HealthChecks__CheckDapr':'false','Observability__UseTracingExporter':'none','Observability__UseMetricsExporter':'none'},
 'read_only':True,'tmpfs':['/tmp'],'cap_drop':['ALL'],'security_opt':['no-new-privileges:true']}}}
open(target,'w').write(json.dumps(config))
PY
docker compose -p "$project" -f "$work/compose.json" up --build -d
port="$(docker compose -p "$project" -f "$work/compose.json" port finance 8080 | awk -F: '{print $NF}')"
for attempt in {1..60}; do
  if curl -fsS "http://127.0.0.1:$port/health/ready" >/dev/null; then
    echo 'PASS: isolated Compose build/start/readiness; cleanup follows'; exit 0
  fi
  sleep 1
done
docker compose -p "$project" -f "$work/compose.json" logs finance
exit 1
