#!/usr/bin/env bash

FASTFOOD_DOCKER_DEMOS_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
FASTFOOD_REPO_ROOT="$(cd -- "$FASTFOOD_DOCKER_DEMOS_DIR/../.." && pwd)"
FASTFOOD_SRC_DIR="$FASTFOOD_REPO_ROOT/src"

# Use a subshell so cleanup belongs to this container, including on a failed probe.
smoke_finance_image() (
  set -euo pipefail
  local image="$1" report_dir="${2:-}" container address path response
  container="$(docker run --detach --publish 127.0.0.1::8080 \
    --read-only --tmpfs /tmp:rw,noexec,nosuid,size=16m \
    --cap-drop ALL --security-opt no-new-privileges --memory 512m --cpus 0.5 \
    --env FeatureManagement__UseInMemoryDatabase=true \
    --env HealthChecks__CheckDapr=false "$image")"
  trap 'docker rm --force "$container" >/dev/null' EXIT
  address="$(docker port "$container" 8080/tcp)"
  local url="http://$address"
  for _ in {1..60}; do
    if curl --fail --silent "$url/health/live" >/dev/null; then break; fi
    sleep 0.5
  done
  for path in health/live health/ready api/revenuereport/ByYear/2025; do
    if ! response="$(curl --fail --silent --show-error "$url/$path")"; then
      docker logs "$container" >&2
      return 1
    fi
    if [[ -n "$report_dir" ]]; then
      printf '%s\n' "$response" > "$report_dir/${path//\//-}.txt"
    fi
    echo "HTTP OK: /$path"
  done
  docker inspect "$container" --format 'User={{.Config.User}} ReadOnly={{.HostConfig.ReadonlyRootfs}} CapDrop={{json .HostConfig.CapDrop}} SecurityOpt={{json .HostConfig.SecurityOpt}} Memory={{.HostConfig.Memory}} NanoCpus={{.HostConfig.NanoCpus}}'
  echo "Smoke test passed: $image"
)

scan_finance_image() (
  set -euo pipefail
  local image="$1" report_dir="$2"
  command -v trivy >/dev/null || { echo "Install Trivy to run the scan demo." >&2; return 1; }
  mkdir -p "$report_dir"
  docker image inspect "$image" --format 'Scanned image ID={{.Id}}'
  trivy image --image-src docker --scanners vuln --ignore-unfixed=false --list-all-pkgs \
    --format json --output "$report_dir/vulnerabilities.json" "$image"
  trivy --version
  trivy convert --format spdx-json --output "$report_dir/sbom.spdx.json" "$report_dir/vulnerabilities.json"
  echo "Reports: $report_dir"
  echo "Gate policy: HIGH/CRITICAL vulnerabilities, including unfixed findings."
  trivy convert --scanners vuln --severity HIGH,CRITICAL --exit-code 1 "$report_dir/vulnerabilities.json"
)
