#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib.sh"
MODE="${1:-check}"
case "$MODE" in check|build|runtime|evidence|scan) ;; *) echo "Usage: bash demos/DockerDemos/run.sh [check|build|runtime|evidence|scan]" >&2; exit 2 ;; esac
for tool in docker curl; do command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 1; }; done
docker info --format 'Docker server: {{.ServerVersion}}'
docker buildx version
if [[ "$MODE" == check ]]; then
  echo 'Docker and Buildx are available.'
  exit 0
fi
REPORT_DIR="$FASTFOOD_REPO_ROOT/artifacts/docker-demos/$(date -u +%Y%m%dT%H%M%SZ)-$$"
mkdir -p "$REPORT_DIR"
export BUILDKIT_PROGRESS=plain
# Do not enable shell tracing: a caller can supply a real NuGet config path.
exec > >(tee "$REPORT_DIR/$MODE.log") 2>&1
printf 'Docker demo: %s\nUTC: %s\nCommit: %s\n' "$MODE" "$(date -u +%FT%TZ)" "$(git -C "$FASTFOOD_REPO_ROOT" rev-parse HEAD)"
CONTEXT_COPY=''
cleanup() {
  if [[ -n "$CONTEXT_COPY" ]]; then rm -rf -- "$CONTEXT_COPY"; fi
}
trap cleanup EXIT
case "$MODE" in
  build)
    command -v rsync >/dev/null || { echo 'rsync is needed for the disposable source-change context.' >&2; exit 1; }
    bash "$FASTFOOD_DOCKER_DEMOS_DIR/01_Basics/04_Caching/run.sh"
    echo 'Repeat unchanged inputs: expect CACHED restore and publish.'
    bash "$FASTFOOD_DOCKER_DEMOS_DIR/01_Basics/04_Caching/run.sh"
    CONTEXT_COPY="$(mktemp -d "${TMPDIR:-/tmp}/fastfood-docker-demo.XXXXXX")"
    rsync -a --exclude bin --exclude obj --exclude node_modules --exclude .git --exclude .env "$FASTFOOD_SRC_DIR/" "$CONTEXT_COPY/"
    printf '\n// Docker demo: source-only change for run %s.\n' "${REPORT_DIR##*/}" >> "$CONTEXT_COPY/services/finance/FinanceService/Program.cs"
    echo 'Source-only change: expect cached restore, rerun source COPY and publish.'
    docker build --file "$FASTFOOD_DOCKER_DEMOS_DIR/01_Basics/04_Caching/Dockerfile" \
      --tag financeservice-demo-source-change "$CONTEXT_COPY"
    smoke_finance_image financeservice-demo-source-change
    ;;
  runtime)
    bash "$FASTFOOD_DOCKER_DEMOS_DIR/04_Hardening/Chiseled/run.sh" "$REPORT_DIR"
    ;;
  evidence)
    bash "$FASTFOOD_DOCKER_DEMOS_DIR/05_TestResultsExtraction/run.sh"
    bash "$FASTFOOD_DOCKER_DEMOS_DIR/06_SecretsInBuild/run.sh"
    ;;
  scan)
    scan_finance_image financeservice-demo-hardening-chiseled "$REPORT_DIR"
    ;;
esac
echo "Demo output: $REPORT_DIR"
