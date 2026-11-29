#!/usr/bin/env bash
# Shared local/CI cache adapter. Authentication belongs to docker login / service connections.
set -euo pipefail
mode="${FASTFOOD_CACHE_MODE:-off}"
ref="${FASTFOOD_CACHE_REF:-}"
cache=()
case "$mode" in
  off) ;;
  read|write)
    [[ "$ref" =~ ^[a-z0-9][a-z0-9._:/-]+:[a-zA-Z0-9_.-]+$ ]] || { echo 'An explicit cache repository:tag is required.' >&2; exit 2; }
    cache+=(--cache-from "type=registry,ref=$ref")
    if [[ "$mode" == write ]]; then
      cache+=(--cache-to "type=registry,ref=$ref,mode=max,ignore-error=true")
    fi ;;
  *) echo 'FASTFOOD_CACHE_MODE must be off, read or write' >&2; exit 2 ;;
esac
echo "BuildKit registry cache: $mode ${ref:-}"
if [[ "$mode" == off ]]; then
  exec docker buildx build "$@"
fi
if docker buildx build "${cache[@]}" "$@"; then exit 0; fi
echo 'Cached build failed; retrying once without registry cache. All build/test gates still apply.' >&2
docker buildx build "$@"
