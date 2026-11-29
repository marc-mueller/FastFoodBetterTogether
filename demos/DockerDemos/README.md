# Docker demos

Hands-on examples using FastFood's ASP.NET Core FinanceService.

| Demo | Topic |
| --- | --- |
| [01_Basics](01_Basics/index.md) | Host publishing, container builds, multi-stage builds and caching |
| [02_ImageSize](02_ImageSize/index.md) | Compare standard, Alpine and chiseled runtime images |
| [03_Scan](03_Scan/index.md) | Vulnerability scanning and software bills of materials |
| [04_Hardening](04_Hardening/index.md) | Non-root execution and runtime restrictions |
| [05_TestResultsExtraction](05_TestResultsExtraction/index.md) | Export TRX and coverage through a named Buildx target |
| [06_SecretsInBuild](06_SecretsInBuild/index.md) | Mount NuGet configuration as a BuildKit secret |

## Requirements

Use Docker with Linux containers, Buildx, Bash and curl. The cache experiment
uses rsync. The deliberate test failure also uses Python 3. Scanning requires
Trivy and access to its vulnerability database. The optional Scout command
requires Docker Scout and an authenticated Docker account.
Host publishing uses the .NET 11 SDK selected by [global.json](../../src/global.json).

## Run the examples

Run the commands in each numbered walkthrough from the repository root.
The shared runner also provides these exercises.

```bash
bash demos/DockerDemos/run.sh check
bash demos/DockerDemos/run.sh build
bash demos/DockerDemos/run.sh runtime
bash demos/DockerDemos/run.sh evidence
bash demos/DockerDemos/run.sh scan
```

- `check` verifies access to Docker and Buildx and checks that curl is installed.
- `build` repeats unchanged inputs, then changes a source file in a disposable
  copy to demonstrate cache invalidation. The source checkout is not modified.
- `runtime` inspects the image user and runtime policy, then checks the health
  endpoints and revenue API with a read-only filesystem and resource limits.
- `evidence` exports both Finance test suites, builds the gated runtime image,
  and demonstrates a BuildKit secret mount.
- `scan` scans the image produced by `runtime`, saves an SBOM and vulnerability
  report, and returns nonzero for HIGH/CRITICAL findings, including unfixed ones.

The shared runner writes logs and HTTP or scan reports under
`artifacts/docker-demos/`. The evidence lab exports its test files to
`05_TestResultsExtraction/TestResults/<run-id>/`. Smoke tests use an ephemeral
loopback port, in-memory storage and a disabled Dapr readiness check.
Each test removes its container. Local images remain available for inspection.

The numbered walkthroughs include additional commands for the four basic build
patterns, image-size comparison, full runtime, standalone scanner and deliberate
test failure. Start with [Docker basics](01_Basics/index.md). The
[delivery workflow](../../docs/delivery/pipelines.md) describes the registry,
attestation, scan and signing steps used by CI.
