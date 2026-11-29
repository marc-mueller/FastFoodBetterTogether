#!/usr/bin/env bash
# Exercise real failing xUnit tests without modifying the working tree.
set -euo pipefail
root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
work="$(mktemp -d)"
output="${1:-$root/output/failed-test-fixture}"
mkdir -p "$output"; output="$(cd "$output" && pwd)"
trap 'rm -rf -- "$work"' EXIT
# Copy the build context with the same important exclusions as .dockerignore.
rsync -a --exclude bin --exclude obj --exclude node_modules --exclude .env --exclude .git --exclude TestResults "$root/src/" "$work/src/"
cat > "$work/src/services/finance/FinanceService.Common.Unit.Tests/DeliberateFailure.cs" <<'CS'
namespace FinanceService.Common.Unit.Tests;
public class DeliberateFailure
{
    [Xunit.Fact]
    public void FailureFixture() => Xunit.Assert.True(System.Environment.GetEnvironmentVariable("FASTFOOD_FAILURE_FIXTURE") == "pass");
}
CS
run="fixture-$(date +%s)"
args=(--file "$work/src/services/finance/FinanceService/Dockerfile" --build-arg "EVIDENCE_RUN_ID=$run" --progress=plain)
docker buildx build "${args[@]}" --target test-results --output "type=local,dest=$output/evidence" "$work/src" > "$output/collection.log" 2>&1
python3 - "$output/evidence" <<'PY'
import json,pathlib,sys
root=pathlib.Path(sys.argv[1]); first=json.loads((root/'FinanceService.Common.Unit.Tests/status.json').read_text()); second=json.loads((root/'FinanceService.Unit.Tests/status.json').read_text())
assert first['exitCode'] != 0 and second['exitCode'] == 0, (first,second)
assert (root/'FinanceService.Common.Unit.Tests/results.trx').stat().st_size > 0
assert (root/'FinanceService.Unit.Tests/results.trx').stat().st_size > 0
print('PASS: failed first suite and successful later suite both exported evidence')
PY
if docker buildx build "${args[@]}" --target final "$work/src" > "$output/final.log" 2>&1; then
  echo 'ERROR: final image bypassed the failed test gate' >&2; exit 1
fi
grep -q 'Evidence rejected' "$output/final.log"
echo 'PASS: final image fails with preserved failed-test evidence'
