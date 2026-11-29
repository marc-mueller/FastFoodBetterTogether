# Full FastFood on standalone kind

Run from the FastFood repository root. This is separate from the introductory
[Finance Kubernetes workshop](../README.md), Docker Compose and AKS. Local scripts
are Bash (macOS Bash 3.2 works), with `jq` and Mike Farah `yq` v4 for structured
configuration. They do not invoke or modify `pipelines/`, and require no Python or
other source checkout. Application Dockerfiles still enforce the shared
`src/build/Evidence` test gates.

## Quick start

Install Docker Desktop, Helm 3 or 4, jq, yq v4 and mkcert through your normal
workstation package manager. Start Docker Desktop with Linux containers; **leave
its built-in Kubernetes disabled**. Tool installation below downloads pinned,
checksum-verified public distributions into the ignored `.local-demo/bin` directory.
It does not change your global PATH or Kubernetes context.

```bash
./local-demo tools
# These alternatives coexist with Compose using 80/443 on this workstation.
./local-demo doctor --http-port 18080 --https-port 18443
./local-demo certs --http-port 18080 --https-port 18443
./local-demo hosts
```

Two explicit workstation actions are needed for normal browser access:

1. Review the block printed by `hosts`, then use `sudoedit /etc/hosts` to add or
   replace only the block between `# BEGIN fastfood-local` and `# END fastfood-local`.
   Leave unrelated entries alone. Individual names are required; hosts files do
   not support wildcards.
2. Run `mkcert -install` yourself to install the local CA trust. The scripts do
   **not** perform this step. Firefox may need its own trust setup/restart.

Then prepare and start:

```bash
./local-demo prepare --profile full --database in-memory
./local-demo build --service all --cache registry
./local-demo up --profile full --database in-memory
./local-demo verify
./local-demo status
```

For a first build, `build` creates the registry and isolated builder; it does not
need a running cluster. Alternatively, `up --skip-application` starts the supporting
stack first so you can inspect it while preparing application releases. No signing
identity or Azure access is needed; signature verification defaults to `off`.

Open these URLs (substitute your configured HTTPS port):

- <https://pos.fastfood.test:18443>
- <https://kitchen.fastfood.test:18443>
- <https://orderstatus.fastfood.test:18443>
- <https://grafana.fastfood.test:18443>

Grafana has anonymous Viewer access for this loopback-only demo. Sign in at
`https://grafana.fastfood.test/login` (include your port when not using 443) as
`admin` for Explore and administration. At the end of `./local-demo up` (including
`up --skip-application`), the output includes Grafana's URL, username and generated
password in plain text for convenient local-demo sign-in. On macOS, you can also
copy the password directly to the clipboard:

```bash
jq -rj '.grafana' .local-demo/credentials.json | pbcopy
```

Paste it into the login form. The password is generated locally, not `admin`.
Choose **Dashboards** to see the provisioned dashboards; **Starred** only lists
dashboards you have starred. Anonymous access stays Viewer; signing in does not
grant administrative access to anonymous visitors.

The order-status hostname is `orderstatus.fastfood.test`, matching Compose's naming.
If upgrading from `status.fastfood.test`, rerun `./local-demo hosts` and explicitly
replace the demo's `/etc/hosts` block. The existing wildcard certificate covers
the new name; no certificate regeneration or cluster recreation is needed.

Redis, RabbitMQ,
SQL and OTLP/query ingestion endpoints have no host ports. `--rabbitmq-ui` explicitly
adds its management route and hostname; its credentials are in the private
`.local-demo/credentials.json`, never in documentation or Helm values.

## Lens and command safety

In Lens, add **`/Users/marc/Repos/Demo/FastFood/.local-demo/kubeconfig`** and select
`kind-fastfood-local`. On another workstation, use that checkout's absolute path.
No merge into `~/.kube/config` is required. For manual commands:

```bash
kubectl --kubeconfig "$PWD/.local-demo/kubeconfig" --context kind-fastfood-local get pods -A
helm --kubeconfig "$PWD/.local-demo/kubeconfig" --kube-context kind-fastfood-local list -A
```

Every scripted Kubernetes operation uses this explicit kubeconfig/context. Before
mutation it checks recorded Docker node IDs, kind labels, API port and kube-system
namespace UID. Registry, builder, volume and network ownership is checked separately.
A conflicting same-name resource is refused, never adopted automatically. The CLI
serializes operations with `.local-demo/command.lock`; after a killed process,
inspect the PID before removing a stale lock. A hard kill during first cluster
creation can leave an unrecorded cluster: inspect `cluster-create.log` and the
named containers; do not edit the ownership record to adopt an unrelated cluster.

## Layout and traffic

| Namespace | Resources |
|---|---|
| `gateway-system` | Traefik, GatewayClass, Gateway, leaf TLS Secret |
| `dapr-system` | Official Dapr operator, injector, Sentry, placement, Scheduler |
| `fastfood` | Seven application Deployments, actor host, migration/readiness Jobs, Components, app Secrets, HTTPRoutes |
| `fastfood-data` | Redis, RabbitMQ, optional SQL Deployment or SQL Service/EndpointSlice |
| `observability` | Collector, Prometheus, Loki, Tempo, Grafana, their PVCs and Grafana HTTPRoute |

Host loopback → kind's fixed port mappings → NodePorts **30080/30443** → Traefik
Gateway API → HTTPRoutes next to their backends. Namespace labels explicitly permit
route attachment. Backends and routes share namespaces, so no ReferenceGrant is
needed. HTTP redirects include the configured external HTTPS port. Frontends use
same-origin API/SignalR paths; service calls use Dapr/service DNS, never host-file
names. Existing Ingress-based AKS charts remain available.

Dapr is installed from its official, archived Helm chart and awaited before apps.
It manages injection and certificates. Application service accounts disable token
automount; Dapr's injector mounts its own bound authentication token. SQL migration
waiters use their existing narrowly scoped projected token/RBAC. The application
containers retain non-root users, dropped capabilities and read-only root filesystems.
Bounded `/tmp` volumes support runtime and DacFx temporary files.

Redis is the state/actor store. RabbitMQ matches Compose pub/sub. Set `--pubsub redis`
for the legacy Kubernetes lesson; the shared Dapr chart still defaults to Redis.
The pinned official Dapr Scheduler chart fixes its StatefulSet at **three replicas**
even with HA disabled. This demo leaves that official behavior intact, with 1 GiB
claims, a 512 MiB etcd quota and bounded resources, rather than forking the chart.

The supporting services are otherwise single-instance. Prometheus retains 6 hours
or 1 GB; Tempo retains one hour; Loki retains 24 hours (its minimum daily index
period). PVC requests are 1–2 GiB each. kind's local-path provisioner does **not**
enforce filesystem quotas: monitor Docker disk use. Telemetry rate limits/retention
bound ordinary demo growth, but persistent registry/cache storage needs maintenance.
Grafana provisions the existing FastFood dashboard JSON directly from
`infrastructure-dev/grafana/provisioning/dashboards/general` during staging.

## Profiles and database modes

`full` is one control-plane node. `three-node` adds two workers for scheduling and
node-failure exercises. Changing profile or host ports requires explicit cluster
destruction/recreation. Registry/cache and sql-container storage survive it; cluster
PVC contents do not. `down` preserves cluster PVCs. In-memory Finance needs one
replica and loses financial data whenever its process restarts. Redis-backed order
state and RabbitMQ queues persist until data reset or cluster destruction.

| Mode | Behavior |
|---|---|
| `in-memory` | Default. Finance in-memory flag on; migration Job and waiter off. No SQL fallback is attempted. |
| `external` | Create `.local-demo/external-sql.txt`, mode 600, with the full connection string. It becomes an application Secret via stdin. Endpoint must be reachable from pods. |
| `sql-container` | Dedicated AMD64 SQL Server container on kind's Docker network, no host port, retained Docker volume. A Service and managed EndpointSlice give pods stable DNS. |
| `sql-kubernetes` | SQL Deployment/PVC on x86-64 nodes only. ARM64 is rejected before mutation. |

To change from a running in-memory demo to SQL:

```bash
./local-demo down
./local-demo prepare --database sql-container
./local-demo build --service financeservice-dbdeployment
./local-demo up --database sql-container
./local-demo verify
```

SQL Server is not natively supported on ARM64; Microsoft also does not support
emulation. The container mode is an explicit local-demo experiment using Docker
Desktop's AMD64 execution support. If Desktop needs a virtualization/Rosetta setting
change, do it explicitly yourself; this runner never changes Desktop settings.
A bounded readiness failure stops the command and preserves evidence. It never
substitutes another database or switches to in-memory.

Before a SQL Helm deployment, a token-free Pod uses the existing database CLI's
`wait` command to run `SELECT 1` against `master` using the Secret. This proves
pod-to-SQL connectivity before the existing migration Job runs. The migration
creates/updates Finance and the application waits for that Job. Jobs have no TTL;
completion evidence remains available for waiters until a subsequent Helm release
replaces it or you explicitly remove the release. **Helm rollback does not reverse
SQL schema/data changes.** Review compatibility before manual rollbacks.

## Delivery, caching and signatures

```bash
./local-demo build --service financeservice --cache read-write
./local-demo deploy --signature-verification off
./local-demo verify
./local-demo cache-demo --service financeservice
```

`build` exports raw test results **before** applying the gate, builds `test-gate`
and the final image, pushes SBOM/provenance attestations, validates their blob hashes
and platform subjects, scans the immutable image with Trivy, and updates the
known-good release map only after success. HIGH/CRITICAL findings, including unfixed
ones, stop the local gate; there are no implicit local exceptions. Failed test,
scan and build evidence stays under `.local-demo/runs/<run>/`. `deploy` checks file
hashes, requires every service's release record, deploys digest references, waits
for rollout, then compares container runtime image IDs to the recorded index/platform
digests. Selected builds update only that service's release record.

The loopback registry uses **`127.0.0.1:5001/apps/<service>`**. BuildKit shares only
the task-owned registry's network namespace, so its loopback endpoint works for
push as well as pull. kind containerd explicitly maps that exact logical registry
to the registry container's DNS/port on the kind network. This keeps digest/signature
subjects consistent. Only the dedicated builder and that registry use HTTP; public
registries and ACR TLS settings are not weakened. Registry-backed caches live under
`cache/<service>:linux-<architecture>`, separate from application repositories.
`--cache-repository cache/lesson` selects another local cache namespace.

Cache modes: `off`, `read`, and `read-write` (`registry` is an alias). Cache failure
retries a normal build with the same test gates. `cache-demo` records three measured
runs: warm-up, a fresh builder using registry cache, and an unavailable cache
endpoint. Inspect `*-timings.json` and `CACHED` log lines; no fixed speedup is promised.

Optional offline signing lessons:

```bash
./local-demo signature-test       # unsigned and wrong signer must fail
./local-demo sign-fixture         # local disposable identity only
./local-demo deploy --signature-verification required
```

The fixture private key lives in ignored `.local-demo/fixture`, never in the build
context or cluster. Strict Notation trust uses explicit local repository scopes
and a specific certificate subject. Required mode checks signatures again immediately
before Helm; any missing/invalid/wrong-signer result stops deployment. It never
changes to `off` automatically. Azure Key Vault signing and Azure release trust
remain completely separate. Delete the fixture directory explicitly to discard
its identity; existing signatures then need their original public trust or re-signing.

## Online preparation and offline rehearsal

```bash
./local-demo prepare
./local-demo build --service all --cache registry
./local-demo up
./local-demo verify
./local-demo seal-offline
./local-demo offline-check --offline
./local-demo offline-rehearsal
```

Preparation archives the pinned kind node, registry, builder, controller images,
injected Dapr image, Helm test and migration waiter images, data/telemetry images,
probe image and application build bases. It archives chart packages and CRDs with
checksums, and records the actual platform/image IDs. `tools` retains verified public
tool archives. Scanned application indexes, attestations and optional signatures
remain in the persistent local registry; the known-good map is sealed with evidence.
Do not delete that registry before an offline talk.

SDK, runtime, Node and SBOM-generator images are also mirrored under `build-base/`
in the local registry. Local builds use their recorded digests, including frontend
Node overrides; the Dockerfile defaults used by Compose and CI remain unchanged.

`seal-offline` refreshes the scanner DB, records its age and hashes the local
configuration. `offline-check` refuses missing/changed artifacts, changed digests
or a DB older than seven days. It never refreshes silently. Reseal online after
configuration/build changes. No public Helm repository or Azure endpoint is used
by `up --offline` or `deploy --offline`.

`offline-rehearsal` temporarily rejects public egress **inside only the owned kind
nodes**, verifies public egress is blocked from a probe Pod, redeploys/restarts the
prepared application and runs the complete order/telemetry checks. It restores its
specific firewall chains on exit; `offline-unblock` recovers them after a hard kill.
It does not disconnect the workstation, alter Desktop settings or affect Compose.

Distinguish three cases:

- **Prepared deployment/restart:** archived infrastructure plus local immutable
  application images; the baseline conference path.
- **Warm builds:** `build --offline --service financeservice --cache read` uses the
  prepared builder/package layers, denies public builder/RUN egress and disables
  scanner updates. Missing metadata/package layers produce a retained
  failure, not an online fallback. Rehearse the exact service/source change beforehand.
  A successful gated offline build advances the prepared release map without
  changing scanner age. Required signature verification still requires signing
  the new digest with the prepared local fixture before deployment.
- **Arbitrary clean builds:** may require NuGet/npm feeds. A registry layer cache is
  not a general offline package mirror. Do not promise a clean offline build on stage.

## Configuration, lifecycle and troubleshooting

Persisted non-secret configuration is `.local-demo/config.json`; use CLI flags for
normal changes. `--http-port/--https-port` default to 80/443 and conflicts are detected.
A local `.local-demo/support.values.yaml` can override the support chart values
for a rehearsal; review rendered manifests after changes. Images/chart/tool versions
live in `versions.json`, `tool-pins.json` and the two controller values files.
Known compatibility: kind 0.31.0, Kubernetes 1.35.0, kubectl 1.34–1.36, Helm 3/4,
Traefik chart 41.5.0/controller 3.7.13, Gateway API 1.6.3, Dapr 1.19.1.
Do not use floating chart updates immediately before a talk.

```bash
./local-demo diagnostics
./local-demo down                                # stop workloads, retain data
./local-demo up                                  # resume/reconcile
./local-demo reset-data --confirm fastfood-local # explicit cluster app/data loss
./local-demo destroy-cluster --confirm fastfood-local
./local-demo builder-reset                       # only owned BuildKit cache
./local-demo cache-purge --service financeservice --confirm fastfood-local-registry-cache
./local-demo remove-registry --confirm fastfood-local-registry
```

Normal teardown does not remove registry caches, SQL volume, hosts entries or trust.
`reset-data` never touches an external database; it deletes owned data namespaces,
including scheduler and telemetry PVCs, plus the owned sql-container volume.
`destroy-cluster` loses cluster PVC data and retains registry/SQL Docker volumes.
There is no global prune. Cache tags are overwritten per service/platform; old blobs
can accumulate. For targeted GC, stop builds, stop the owned registry, then use a
one-shot `registry:3.0.0 garbage-collect /etc/distribution/config.yml` container with
only its named volume mounted at `/var/lib/registry`; restart the registry afterwards.
Use `--delete-untagged` only after considering retained application digests/signatures;
removing the entire owned registry is the explicit full reset.

`certs` renews the leaf; run `up` to update the Gateway Secret. The CA private key
stays in `mkcert -CAROOT`, outside repository and cluster. `mkcert -uninstall` is the
explicit trust removal action (it may affect other local demos using that CA).
Remove only this demo's hosts block manually when desired. All generated data is
ignored under `.local-demo`, outside `src/`; existing Docker ignore rules also
exclude credentials/keys. Never copy state into a Docker build context.

Diagnostics collect resource summaries/events/routes/PVC status, not Secrets,
environment variables or raw application logs. Inspect private logs carefully.
Common failures: port collision with Compose, stale scanner DB, mismatched tool
version, missing local release after a failed scan, SQL emulation failure, or stale
ownership state. Keep failed Jobs and logs until the lesson is diagnosed.
Metrics-server is not a baseline dependency; Lens can inspect resources without it.
Install it separately only for an explicitly prepared metrics/HPA lesson.

## Validation and primary references

Run `bash demos/Kubernetes/local/test.sh` for shell/chart/safety contracts and
`./local-demo verify` for live order, actor, workflow, pub/sub, telemetry, HTTPS,
WebSocket and image identity checks. See [VALIDATION.md](VALIDATION.md) for what was
actually exercised on this workstation and remaining limitations.

Primary references used for version-dependent behavior:
[kind registry/network namespaces](https://kind.sigs.k8s.io/docs/user/local-registry/),
[kind 0.31.0 node digests/platforms](https://github.com/kubernetes-sigs/kind/releases/tag/v0.31.0),
[Docker Desktop networking](https://docs.docker.com/desktop/features/networking/),
[Gateway cross-namespace attachment](https://gateway-api.sigs.k8s.io/guides/user-guides/multiple-ns/),
[Traefik Helm Gateway API](https://github.com/traefik/traefik-helm-chart/blob/v41.5.0/EXAMPLES.md),
[Dapr Kubernetes installation](https://docs.dapr.io/operations/hosting/kubernetes/kubernetes-deploy/),
[SQL Server platform/emulation support](https://learn.microsoft.com/en-us/sql/linux/install-upgrade/quickstart-install-docker?view=sql-server-ver17),
[mkcert trust lifecycle](https://github.com/FiloSottile/mkcert).
