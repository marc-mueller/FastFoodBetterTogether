#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../lib.sh"

IMAGE_NAME="financeservice-demo-secretsinbuild"
SECRET_FILE="${NUGET_CONFIG_FILE:-$SCRIPT_DIR/secretnugetcredentials.config}"
test -f "$SECRET_FILE" || { echo "NuGet configuration not found: $SECRET_FILE" >&2; exit 1; }

docker build --tag "$IMAGE_NAME" --file "$SCRIPT_DIR/Dockerfile" --target final \
  --secret "id=nugetconfig,src=$SECRET_FILE" "$FASTFOOD_SRC_DIR"

smoke_finance_image "$IMAGE_NAME"
echo "Restore used the mounted NuGet configuration. The published Finance image passed its smoke test."
