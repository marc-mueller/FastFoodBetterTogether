# Local validation record

Workstation rehearsal: 17 November 2026. Docker Desktop Linux engine on ARM64,
16 CPUs and about 27.4 GiB assigned memory. Existing Compose containers remained
running throughout, on their original ports. The demo uses 18080/18443 and registry
5001. No Azure operations, commits, host-file edits, CA trust installation, Docker
Desktop settings changes or global Docker cleanup were performed.

## Completed checks

- Bash 3.2 syntax and local shell/chart contracts; Helm lint of both local charts;
  no local Python scripts or calls into `pipelines/`; `git diff --check`.
- Existing delivery regression suite: 45 tests passed. Those existing tests use
  Python; the new local runtime does not. Existing Compose configuration validates.
- All eight application/migration images built with Dockerfile test gates, raw
  evidence, SBOM/provenance, immutable local registry pushes and strict vulnerability
  scans. Host, BuildKit and kind registry access exercised.
- Full in-memory and SQL-container application acceptance: POS/state order, actor
  order and workflow order; payment, RabbitMQ pub/sub, kitchen completion, Finance,
  status frontend and served state. All seven application Deployments healthy.
- SQL Server AMD64 container ran under Docker Desktop emulation on ARM64. A Pod
  reached the stable SQL Service and completed `SELECT 1`; the existing migration
  Job completed and Finance used SQL successfully. This is a local observation,
  **not Microsoft support for ARM64/emulation**.
- Prometheus application metrics, Loki application logs, Tempo application traces
  and a synthetic trace retrieved; Grafana data sources provisioned.
- Gateway/HTTPRoute acceptance and resolved references, TLS chain/SNI using mkcert's
  explicit CA file and curl `--resolve`, and all three SignalR WebSocket upgrades.
  OS/browser trust and host resolution were not changed to perform these checks.
- Digest references checked against release evidence and runtime platform manifests.
  containerd can report an older index for identical platform content with different
  attestations; verification resolves that index and requires the exact recorded
  platform manifest. Application containers do not receive Kubernetes API tokens.
- Required verification rejected an unsigned application release before Helm.
  Separate fixture tests rejected unsigned and wrong-signer artifacts, accepted
  the trusted signer; signed application deployment in required mode succeeded.
- Repeat bootstrap, down/up, explicit data reset and recovery exercised. Reset
  removed only demo data, including its SQL container/volume. Dapr's retained CRDs
  are preserved on reinstall to avoid overwriting operator-managed webhook fields.
- A fresh cluster was created with `up --offline` after explicit cluster destruction;
  retained registry images/cache and prepared image archives were reused successfully.
- The isolated offline rehearsal blocked public node/pod egress, confirmed that
  block from a Pod, redeployed/restarted all application workloads, then passed
  the complete state/actor/workflow order, telemetry, TLS and WebSocket checks.
  Its temporary firewall rules were removed afterwards.
- A warm Finance build with public builder/RUN egress blocked passed test export
  (24 s), test gate (1 s), image publication (1 s) and scanning (1 s). It used the
  locally mirrored base images and retained scanner DB without refreshing it.
- Ownership refusal and explicit context arguments covered by shell checks.
  A live status invocation with deliberately invalid ambient `KUBECONFIG` and
  `KUBERNETES_MASTER` still reached only the recorded demo cluster. Dedicated
  kubeconfig leaves the user's normal kubeconfig untouched.

## Cache observations

Measured Finance builds before the final local base-image mirroring change:

| Run | Test export | Test gate | Image | Scan |
|---|---:|---:|---:|---:|
| Warm builder | 24 s | 1 s | 3 s | 1 s |
| Recreated builder, registry cache | 33 s | 1 s | 13 s | 1 s |
| Unavailable cache endpoint | 25 s | 1 s | 2 s | 1 s |

Fresh-builder logs contain actual `CACHED` steps. The unavailable-cache run still
passed tests, attestation and scan gates. These measurements demonstrate cache
reuse/fallback; they do not demonstrate a speedup. Raw timing/evidence files remain
under ignored `.local-demo/runs/`.

A momentary resource sample before SQL showed approximately 3.29 GiB for the kind
node, 59 MiB for the registry and 519 MiB for BuildKit. During a later SQL/build
sample these were 4.92 GiB for kind, 1.15 GiB for SQL and 1.16 GiB for BuildKit.
This is not a peak capacity
benchmark. Reserve at least the preflight minimum 4 CPUs/8 GiB; allow more headroom
for simultaneous Compose, SQL emulation and builds. Archived prepared images used
about 3.1 GiB before local base mirroring; registry/build caches need additional disk.

## Remaining platform/manual checks

- Three-node scheduling/failure profile, external SQL and x86-64 SQL-in-Kubernetes
  have not been rehearsed on this ARM64 machine.
- Lens UI import and browser UI interactions after explicit hosts/trust setup are
  manual checks. HTTP/API, TLS and WebSocket paths were exercised automatically.
- Arbitrary clean offline builds are not promised; package feeds may be required.
  Prepared deployment and exact warm-build rehearsals are separate acceptance cases.
- No physical workstation-network disconnect was performed. The isolated offline
  rehearsal blocks public egress only inside task-owned containers.

Private evidence locations: `.local-demo/validation/`, `.local-demo/runs/`,
`.local-demo/signature-test/`, `.local-demo/fixture/verify/` and controller/install
logs in `.local-demo/`. Do not publish that state directory: it also contains local
credentials and leaf/fixture keys.
