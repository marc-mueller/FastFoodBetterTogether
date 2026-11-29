# Local validation record

Validation date: 2026-11-17. Repository changes were not committed or pushed. No Azure resources/configuration/credentials were changed and no image was pushed to ACR.

This section records the original local-only implementation. The later user-authorized Azure work, 45-test result, completed resources and outstanding prerequisites are recorded separately in [aksDemo setup](aksdemo-setup.md).

## Executed locally

- All eight application images built and loaded: Finance, Finance migration CLI/SQL schema, Order, Order actors, Kitchen, and all three frontends.
- Exported evidence from all seven test-bearing images passed the common gate: **86 .NET tests and 6 Vitest tests**, with .NET coverage, frontend lint status, logs, and original exit codes. The final gate also accepted every actual exported suite after the identity-completeness checks were tightened.
- A deliberately failing xUnit test in a temporary Finance context exported the failing common suite **and** the later successful service suite. Its ordinary `final` image build failed at `test-gate`. No working-tree test was changed for the fixture.
- **39 delivery regression tests** passed, including failed/zero/missing/empty/malformed/incomplete/stale evidence, exact suite identities, wrong producer/digest, HIGH unfixed vulnerability blocking and expiring exceptions, scanner errors, index-versus-platform runtime digests, Secret modes, packaged charts, cache-denial fallback, and explicit context commands.
- The same regression suite and the .NET gate built and ran from an isolated clean source snapshot without either reference repository.
- Source and packaged Helm Secret modes rendered successfully, conflict/incomplete modes failed, umbrella chart lint passed, and dependency packaging was byte-for-byte reproducible.
- Direct `docker compose config --quiet` passed. A separate, uniquely named Compose project built and started Finance in in-memory mode with a read-only filesystem, reached `/health/ready`, and was torn down. The user's existing full stack was left running; full-stack startup/teardown was not rerun because its fixed container names/ports were already in use.
- A real Finance migration image was published directly into a disposable Docker-network registry with SBOM and max provenance. Registry readback verified the BuildKit index digest, SPDX and SLSA v1 blob hashes, and each attestation's platform-manifest subject.
- A disposable registry fixture rejected unsigned artifacts and signatures from the wrong identity, then accepted strict verification from the expected signer. The shared CD wrapper also verified the exact subject and produced its receipt. Only temporary fixture keys were used.
- Bash/Python/YAML parsing and `git diff --check` passed.

The Kubernetes context regression uses command-recording fixtures: the training cluster is reported as already existing while another current context is selected, and every cluster command still carries the intended context. The incompatible-context case fails before mutation. A live kind cluster was not created during this validation.

An additional diagnostic scan used the workstation's Trivy 0.76.2 and its existing 2026-11-07 database on the local Finance image: two MEDIUM and one LOW findings, no HIGH/CRITICAL findings. This was a **local diagnostic**, not proof of the pinned CI scanner with a current vulnerability database. CI was pinned to Trivy 0.73.0 at the time of that scan.

## PR 341 validation on 2026-11-18

Trivy 0.76.2 reproduced the four picomatch findings with the original frontend lockfiles and the generated POS lockfile. After updating the dependencies and rebuilding the .NET 11 POS in a clean checkout, the filesystem scan examined 36 targets and reported zero vulnerabilities and zero secrets with the November 18 database. All three frontend production builds, six frontend tests and 45 delivery tests passed. Azure DevOps compiled the initializer, cleanup and seven CD definitions in preview mode using the existing demo bindings.

## Observed cache fixture

Docker Desktop 29.9.3; docker-container builders; Linux AMD64 .NET fixture on an ARM64 host. The first builder was removed before importing into the second.

| Phase | Observed elapsed seconds |
| --- | ---: |
| Cold builder, restore/publish and cache export | 449.462 |
| Fresh builder importing registry cache | 4.873 |
| Source-only change | 32.339 |
| Registry stopped, normal build succeeds | 27.950 |

These are fixture observations, not FastFood application performance claims. Cold time includes base-image downloads and builder startup. The fresh-builder log shows cache import, cached build steps and a **23.10 kB** output layer transfer; no reliable aggregate network-byte counter was available. The unavailable case logs the failed cache import and still completes the normal build.

The initial timing code compared monotonic clocks across separate Python processes on this host, which produced invalid near-zero measurements. Those values were discarded. The table uses the logs' creation/last-write wall timestamps for that same run. The committed demonstration now uses cross-process wall-clock timestamps. Logs were retained under `/tmp/fastfood-cache-validation` during the task; task-owned builders, registry, and network were cleaned up.

## Configured, requiring Azure operational verification

- Repository-scoped registry identities and protected Azure DevOps resource checks.
- Non-exportable Key Vault certificate, dedicated WIF signer, reviewed public trust, and certificate ownership/contact setup.
- Trusted CI scan/sign/verify/artifact publication and required-mode CD against an actual Azure run.
- AKS deployed-image identity checks with the configured deployment RBAC.
- Signed trust or a reviewed signed mirror for Finance's existing third-party migration waiter. Required mode fails closed until that subject is verifiable.
- Migration from historical unsigned stable-main PR baselines to approved signed baselines.

Follow [signing setup](signing.md) for the smallest authorized Azure demonstration. No unexecuted Azure path is asserted to be proven.
