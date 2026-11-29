#!/usr/bin/env bash
# Local build and evidence export. Does not push release images.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
image="${1:-financeservice}"; output="${2:-$root/output/container-evidence/$image}"
run="$(python3 -c 'import uuid; print(uuid.uuid4())')"
dockerfile="$(python3 - "$root/src/build/images.json" "$image" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))[sys.argv[2]]['dockerfile'])
PY
)"
common=(--file "$root/src/$dockerfile" --build-arg "EVIDENCE_RUN_ID=$run" --progress=plain)
[[ -z "${FASTFOOD_BUILDER:-}" ]] || common+=(--builder "$FASTFOOD_BUILDER")
if [[ "$image" != financeservice-dbdeployment ]]; then
  # Unique run subdirectory prevents stale evidence satisfying a subsequent gate.
  bash "$root/pipelines/scripts/buildx.sh" "${common[@]}" --target test-results \
    --output "type=local,dest=$output/$run" "$root/src"
  echo "Raw evidence (including failures): $output/$run"
fi
bash "$root/pipelines/scripts/buildx.sh" "${common[@]}" --target final --load \
  --tag "fastfood/$image:local" "$root/src"
