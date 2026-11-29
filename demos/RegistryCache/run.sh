#!/usr/bin/env bash
# Docker Desktop and Linux: builders and registry share a private Docker network.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
output="${1:-$root/output/cache-demo-$(date +%s)}"
mkdir -p "$output"; output="$(cd "$output" && pwd)"
work="$(mktemp -d)"
id="ff-cache-$(date +%s)-$RANDOM"
registry="$id-registry"; network="$id-net"; first="$id-cold"; second="$id-warm"
cleanup() {
  docker buildx rm "$first" "$second" >/dev/null 2>&1 || true
  docker rm -f "$registry" >/dev/null 2>&1 || true
  docker network rm "$network" >/dev/null 2>&1 || true
  rm -rf -- "$work"
}
trap cleanup EXIT
cp -R "$root/demos/RegistryCache/fixture" "$work/context"
docker network create "$network" >/dev/null
docker run -d --name "$registry" --network "$network" -p 127.0.0.1::5000 registry:2.8.3 >/dev/null
# HTTP applies ONLY to this private fixture registry in these disposable builders.
printf '[registry."%s:5000"]\n  http = true\n' "$registry" > "$work/buildkitd.toml"
export FASTFOOD_CACHE_MODE=write FASTFOOD_CACHE_REF="$registry:5000/cache:dotnet11-linux-amd64"
measure() {
  local label="$1" builder="$2"
  local start end
  start="$(python3 -c 'import time;print(time.time())')"
  bash "$root/pipelines/scripts/buildx.sh" --builder "$builder" --platform linux/amd64 --progress plain \
    --output "type=local,dest=$work/out" "$work/context" > "$output/$label.log" 2>&1
  end="$(python3 -c 'import time;print(time.time())')"
  python3 - "$label" "$start" "$end" >> "$output/timings.tsv" <<'PY'
import sys
print(f'{sys.argv[1]}\t{float(sys.argv[3])-float(sys.argv[2]):.3f}')
PY
  echo "$label complete; details: $output/$label.log"
}
docker buildx create --name "$first" --driver docker-container --driver-opt "network=$network" --buildkitd-config "$work/buildkitd.toml" >/dev/null
measure cold "$first"
docker buildx rm "$first" >/dev/null
docker buildx create --name "$second" --driver docker-container --driver-opt "network=$network" --buildkitd-config "$work/buildkitd.toml" >/dev/null
export FASTFOOD_CACHE_MODE=read
measure fresh-builder "$second"
grep -q 'importing cache manifest' "$output/fresh-builder.log"
grep -q 'CACHED' "$output/fresh-builder.log"
printf 'System.Console.WriteLine("Source-only change");\n' > "$work/context/Program.cs"
measure source-change "$second"
# Stop only our registry. A changed source prevents a wholly cached solve from masking failure.
docker stop "$registry" >/dev/null
printf 'System.Console.WriteLine("Unavailable registry fallback");\n' > "$work/context/Program.cs"
measure unavailable "$second"
cat "$output/timings.tsv"
echo 'Transfer/layer byte counts are in the plain BuildKit logs where available. Timings include builder startup.'
