# Export test evidence and gate the Finance image

Run this command from the repository root.

```bash
bash demos/DockerDemos/05_TestResultsExtraction/run.sh
```

The lab builds the [FinanceService Dockerfile](../../../src/services/finance/FinanceService/Dockerfile)
twice with the same fresh `EVIDENCE_RUN_ID`.

1. Buildx exports the `test-results` target to the printed `TestResults/<run-id>/`
   directory. Open the folders for `FinanceService.Common.Unit.Tests` and
   `FinanceService.Unit.Tests`. Each contains a TRX report, Cobertura coverage,
   a test log and the original process exit code in `status.json`.
2. Building `final` uses the same collected run. Its `test-gate` verifies both
   suites, test counts, identities and coverage before the runtime image is
   loaded and smoke-tested.

To see what happens on failure, run the repository's fixture from the same
directory. It requires rsync and Python 3.

```bash
bash tests/delivery/failed-container.sh
```

The fixture adds a failing test to a temporary source copy. Collection finishes
both suites. Under `output/failed-test-fixture/evidence/`, compare the failing
common-suite status and TRX with the passing service-suite results. The
`final.log` records the gate rejecting the image. The fixture exits successfully
when it verifies both outcomes.
