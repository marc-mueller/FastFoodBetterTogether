# FastFood Better Together

FastFood is a .NET 11 microservices training system for containers,
Kubernetes, Dapr, observability, feature flags, and secure CI/CD. It includes
three frontends, Finance, Kitchen, state/workflow-based Order Service, and an
actor workload.

This edition showcases **GitHub Repos + Azure Boards + Azure Pipelines**. It is
synchronized with the original FastFood repository's committed `main` at
`63d0b71`, including the kitchen concurrency fix. GitHub-specific PR triggers,
statuses/comments, Boards checks, lifecycle cleanup, CodeQL, Dependabot, and the
Azure Pipelines token extension are retained or adapted to the latest delivery
flow. Start with the [Better Together setup and workflow](pipelines/README.md).

Local builds use .NET SDK **11.0.100**, runtime **11.0.0**, and Node.js
**26.13.1 LTS**. Both `global.json` files pin the SDK. Frontend dependencies
and NuGet dependencies are locked; use `npm ci` and `dotnet restore --locked-mode`
for reproducible installs.

The OpenTelemetry Prometheus exporter, gRPC/EF Core/Redis instrumentation,
and container resource detector currently publish only prerelease packages.
These existing dependencies use `1.21.0-beta.1` alongside the stable `1.21.0`
OpenTelemetry packages; all other direct dependencies use stable releases.

## Local Docker Compose

Prerequisites: Docker Compose, the Smallstep `step` CLI, OpenSSL, and `mkcert`
(run `mkcert -install` once to trust its workstation-local CA).

```bash
cd src
./start-compose.sh -d
docker compose ps
curl --fail http://127.0.0.1:8901/health/ready
```

PowerShell users can run `./start-compose.ps1 -d`. The launchers create a
random local SQL password in ignored `src/.env`, generate ignored Dapr mTLS
certificates when needed, build locked dependencies, and bind published ports to loopback.
The Docker socket is exposed to Traefik only through a read-only API proxy.
Set `FASTFOOD_ROTATE_CERTIFICATES=true` when an intentional local certificate
rotation is required.

After that one-time certificate bootstrap, the familiar workshop commands work
directly and do not require `--env-file`:

```bash
docker compose up -d
docker compose ps
docker compose down
```

For these direct commands, Compose uses the clearly marked local-demo SQL
password from `docker-compose.yml`. Set `MSSQL_SA_PASSWORD` to override it, or
use `start-compose.*` once to create a random `.env` value that subsequent
plain Compose commands load automatically. Existing `.env.local` files are
migrated by the launchers.

Do not use the Compose stack as a production deployment. Its local dashboards,
self-signed certificates, SQL `sa` login, and infrastructure services are
deliberately convenient for a workstation workshop. Use the hardened Helm
charts, managed data services, workload identity, external secret management,
TLS ingress, admission controls, and signed image digests in shared clusters.

## Training paths

- [Docker labs](demos/DockerDemos/01_Basics/index.md)
- [Kubernetes workshop](demos/Kubernetes/README.md)
- [Pipeline labs](demos/Pipelines/HOL/fastfood-templates.md)
- [Feature flags](demos/FeatureFlags/FeatureFlags.md)
- [Tempo observability setup and training](demos/Observability/README.md)
- [Observability queries](demos/Observability/ObservabilityDemoQueries.md)

## Quality gates

```bash
cd src
dotnet restore FastFoodDelivery.sln --locked-mode
dotnet build FastFoodDelivery.sln --configuration Release --no-restore
helm lint chart/fastfood --with-subcharts
```

The solution treats compiler warnings as errors, commits NuGet lock files, uses
non-root read-only runtime images, publishes separate live/ready health checks,
and provides resource limits, disruption budgets, network policies, restricted
security contexts, and image-digest support in every service chart. CI publishes
SBOM/provenance plus digest metadata; CD deploys the exact published digests.

## Container evidence and release verification

Local `docker compose up --build` / `docker compose down` workflows remain unchanged. See the [container delivery quick start](docs/delivery/README.md) for failure-preserving test exports, immutable release manifests, Notation signing and CD verification, Helm Secret modes, explicit training contexts, and optional registry cache demonstrations. Azure signing and registry permissions require the documented one-time setup; local fixtures do not provision cloud resources.
# Full local Kubernetes demo

Use [`./local-demo`](demos/Kubernetes/local/README.md) for the complete application
on standalone kind with Docker Desktop, a local registry, Dapr, Gateway API and
observability. The runner is shell-based and independent of pipeline tooling.
