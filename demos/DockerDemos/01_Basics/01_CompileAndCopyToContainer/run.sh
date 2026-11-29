#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../../lib.sh"

# Run from src so dotnet selects the application's global.json from any caller directory.
cd "$FASTFOOD_SRC_DIR"
project="services/finance/FinanceService/FinanceService.csproj"
context="$(mktemp -d)"
trap 'rm -rf -- "$context"' EXIT
dotnet restore "$project" --locked-mode
dotnet publish "$project" -c Release -o "$context/publish" --no-restore /p:UseAppHost=false
IMAGE_NAME="financeservice-demo-compileandcopy"
docker build --tag "$IMAGE_NAME" --file "$SCRIPT_DIR/Dockerfile" "$context"
smoke_finance_image "$IMAGE_NAME"
