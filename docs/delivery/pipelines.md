# Pipeline configuration and release contract

The existing local templates under `pipelines/build`, `pipelines/security`, and `pipelines/deploy` remain the implementation. All six service CI pipelines use them; Order includes actors and Finance includes the migration image.

CI parameters:

| Parameter | Default | Meaning |
| --- | --- | --- |
| `imageSigning` | `required` | Trusted builds sign and verify; `off` is explicit classroom compatibility. PR builds never use the signing connection. |
| `cacheMode` | `off` | `off`, `read`, or `write`; PR requests for write are reduced to read. |
| `cacheRepository` | `$(azureContainerRegistry)/buildcache` | Separate cache repository; ordinary registry authentication supplies credentials. |

CD parameter `signatureVerification` defaults to `required`. Production and staging inherit it. Isolated PR candidate stages explicitly select `off`, because untrusted PR candidates are deliberately unsigned. The Dapr Component-only chart also explicitly selects `off`: it contains no workload images. There is no fallback from required to off after an error.

## Producer artifacts

1. Each image exports fresh raw test evidence. Publication uses `succeededOrFailed()` so failed TRX, coverage, logs, and statuses are retained. A mandatory common gate blocks candidate publication on invalid evidence. Azure DevOps test/coverage views supplement the raw artifact.
2. BuildKit publishes an **unapproved candidate** tag `candidate-<run>-<attempt>` directly to the registry with max provenance and SBOM. Direct registry output preserves the attestation index.
3. The exact `containerimage.digest` from that image's metadata file is validated. `release-evidence/<image>/release.json` binds repository, digest, commit, producer pipeline/run, test evidence hashes, attestation blob references, platform manifests, and scan/signature information.
4. Registry verification reads the immutable index, its attestation manifests, and their blobs. Every platform needs an SPDX SBOM and SLSA provenance with the correct platform-manifest subject. The index digest and platform digest are deliberately different identities.
5. Trivy scans the immutable subject for every declared image platform. Scanner errors, missing/empty/malformed reports, and HIGH/CRITICAL findings fail. Unfixed findings remain included. `scan-exceptions.json` starts empty; an exception must name the exact subject, CVE, package, owner, reason, review date, and expiry (maximum 30 days). Reports that exist are published even after failures.
6. Trusted required-signing builds invoke the dedicated WIF connection, sign the digest with Key Vault, and immediately verify strict trust. Only then does the manifest become `approved`. Explicit unsigned demo/PR manifests remain `scanned`.
7. The compatibility version tag is assigned to the gated digest without rebuilding. Its resolved digest must match. Helm packages publish only after successful image gates.

CD downloads **CIBuild's** artifacts and resolves the exact `<service>/release.json` files, including the actor/migration manifests. It compares the producer pipeline ID, run ID, and commit to resource metadata. It renders the actual packaged chart with tokenized values, checks its image subjects against the release evidence, verifies required signatures, and deploys those same values. Post-deployment verification checks Pod image IDs against the signed index or its recorded platform manifests. Missing runtime identity fails required mode. Pods must be readable by the deployment identity; injected Dapr sidecars are outside the Helm workload subject set.

`external-images.json` records reviewed exact third-party image subjects that do not originate in this CI run. It **does not bypass signature verification**. Finance's existing migration waiter is pinned there. Required mode intentionally blocks that helper until its publisher signature/trust is configured, or it is mirrored and signed under a reviewed FastFood repository (see signing setup). Do not remove the migration waiter or weaken signature checks to get a green deployment.

## PR baseline versus candidate

`pr-initialize.yml` retains successful stable-main resource selection and version-tag deployment. It explicitly sets the image prefix to empty and verification off for historical unsigned baselines. It never uses `pr/` candidate images. Current PR CI publishes only to `pr/<service>`, and the later service CD stage waits for baseline initialization before upgrading with that candidate's scanned digest. Historical images do not become signed merely because the new pipeline exists.

Finance CD, PR initialization and PR cleanup import `fastfood-releasesecrets` at pipeline scope, after the variable templates. Keep this order: the group supplies `azureSubscription` and overrides the placeholder in `var-commonvariables-release.yml`. A stage-only import is too late for service-connection authorization and causes validation to look for a connection literally named `<providedbysecret-sensitivedata>`. See [Azure Pipelines processing order](https://learn.microsoft.com/en-us/azure/devops/pipelines/process/runs?view=azure-devops#variables). Target infrastructure CD uses the group for runtime Dapr configuration, not an Azure Resource Manager task, so its stage-scoped imports do not have this particular issue.

To migrate baseline initialization to required verification, select a successful newly signed main run, download its release evidence, pass its exact resource producer metadata, enable digest resolution, and use reviewed chart/trust versions. Do not backfill a signature onto an arbitrary historical tag without first recovering and checking its evidence.

## Credential boundaries that must be provisioned

The registry and signing connections below were subsequently provisioned during the authorized [aksDemo setup](aksdemo-setup.md). PR deployment credentials and trusted infrastructure orchestration remain prerequisites; do not treat the entire CD path as operationally verified.

| Connection | Permissions / authorization |
| --- | --- |
| `fastfood-registry-reader` | Read application images, PR candidates, worker images, signatures and (optionally) cache. No writes. |
| `fastfood-pr-publisher` | Write `pr/*` only; read required worker images. No write permission on application release repositories or `buildcache`. No Key Vault/deployment access. |
| `fastfood-build-publisher` | Write the eight application repositories and the dedicated `buildcache` repository. Authorize only trusted main/release builds. |
| `fastfood-container-signing` | Federated ARM connection, dedicated non-exportable signing key access only. No deployment or registry administration. Branch checks and pipeline allowlist required. |

Use ACR repository-scoped ABAC conditions or scoped repository tokens. On a legacy registry where the only identity available has registry-wide AcrPush, **do not expose it to PR jobs**; use a separate candidate registry or provision repository-scoped credentials first. Remove broad/open authorization on old ACR and production deployment connections. An editable YAML branch condition is not an access-control boundary.

Protect production variable groups, environments, signing connections, cache writer credentials, and agent pools with Azure DevOps resource checks outside this repository. Keep untrusted PR execution on separate ephemeral workers without residual trusted Docker/Azure credentials. The aksDemo PR initializer, CD and cleanup use the shared `k8sdemo-deployment` connection. Initialization, cleanup, Finance CD and target infrastructure CD also use the existing `fastfood-releasesecrets` group. Only run reviewed, trusted PR code with these demo bindings. The Kubernetes identity can also deploy to staging and production, and the group's Azure connection provisions Finance SQL databases and workload identities.

Agent prerequisites: Bash, Python 3 with venv/pip, Docker/Buildx, jq, and normal Azure DevOps task dependencies. The scripts install pinned checksum-verified Notation/ORAS/Trivy distributions into task-owned tool directories. Helm remains versioned through the existing templates. No host restore cache is added for work that executes inside Docker.

The nightly security pipeline uses the same container scan policy, includes actors and migration, and resolves each selected version tag once before scanning its digest. It expects platform-index releases from the BuildKit producer; it does not bless historical tag-only images as signed.
