#!/usr/bin/env bash
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
work="$(mktemp -d)"; name="ff-attestation-$(date +%s)-$RANDOM"
network="$name-net"; builder="$name-builder"
output="${1:-$root/output/attestation-fixture}"
mkdir -p "$output"; output="$(cd "$output" && pwd)"
cleanup() { docker buildx rm "$builder" >/dev/null 2>&1 || true; docker rm -f "$name" >/dev/null 2>&1 || true; docker network rm "$network" >/dev/null 2>&1 || true; rm -rf -- "$work"; }
trap cleanup EXIT
python3 "$root/pipelines/scripts/install-tools.py" "$work/bin" oras
export PATH="$work/bin:$PATH"
docker network create "$network" >/dev/null
docker run -d --name "$name" --network "$network" -p 127.0.0.1::5000 registry:2.8.3 >/dev/null
port="$(docker port "$name" 5000/tcp | awk -F: '{print $NF}')"
export FASTFOOD_FIXTURE_REGISTRY="127.0.0.1:$port"
repository="$FASTFOOD_FIXTURE_REGISTRY/financeservice-dbdeployment"
printf '[registry."%s:5000"]\n  http = true\n' "$name" > "$work/buildkitd.toml"
docker buildx create --name "$builder" --driver docker-container --driver-opt "network=$network" --buildkitd-config "$work/buildkitd.toml" >/dev/null
# Builder DNS and host loopback are two addresses for this same disposable registry.
# Its OCI digests are content identities and do not change with the access address.
docker buildx build --builder "$builder" --file "$root/src/services/finance/FinanceService.Db.Cli/Dockerfile" \
  --tag "$name:5000/financeservice-dbdeployment:fixture" --provenance=mode=max --sbom=true --push \
  --metadata-file "$output/metadata.json" "$root/src"
python3 "$root/pipelines/scripts/release.py" candidate --metadata "$output/metadata.json" \
  --repository "$repository" --commit "$(git -C "$root" rev-parse HEAD)" --run 1 --pipeline 1 \
  --tests unused-build-only-migration --output "$output/release"
echo 'PASS: published index, SPDX/SLSA blobs, and platform subjects match the exact candidate digest'
