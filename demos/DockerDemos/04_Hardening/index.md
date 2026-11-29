# Run Finance with its runtime restrictions

From the repository root, run Finance first on the full ASP.NET runtime and
then on the chiseled-extra runtime used by the deployed service.

```bash
bash demos/DockerDemos/04_Hardening/BaseImage/run.sh
bash demos/DockerDemos/run.sh runtime
```

The second command runs the [chiseled lab](Chiseled/run.sh) and saves the HTTP
responses and Docker inspection output under `artifacts/docker-demos/`.
Both images use the .NET image's `$APP_UID`. The full image includes a shell;
the chiseled image omits it. Both scripts apply the same Docker runtime flags.

| What to inspect | Expected result |
| --- | --- |
| Image user and privileges | Non-root UID, all Linux capabilities dropped, `no-new-privileges` enabled |
| Filesystem | Read-only root with a writable, size-limited tmpfs at `/tmp` |
| Resource limits | 512 MiB memory and half a CPU, matching the Finance chart limits |
| `/health/live` | The application can respond independently of its dependencies |
| `/health/ready` | The enabled readiness checks pass |
| `/api/revenuereport/ByYear/2025` | The controller returns five generated CHF revenue entries for 2025 |

The standalone lab sets `FeatureManagement__UseInMemoryDatabase=true` and
`HealthChecks__CheckDapr=false`. The revenue endpoint generates demo data on
each request. Compose starts SQL Server and a Dapr sidecar. With the Dapr
check enabled, readiness depends on the sidecar's outbound health endpoint.
Kubernetes uses the separate live and ready URLs and specifies the
`RuntimeDefault` seccomp profile. Compare the [Compose service](../../../src/docker-compose.yml)
and [Finance chart defaults](../../../src/services/finance/FinanceService/chart/financeservice/values.yaml).

## Inspect the running service

After building the chiseled image above, run it in the foreground. This example
uses loopback port 18087 so you can call the service from a second terminal.

```bash
docker run --rm --publish 127.0.0.1:18087:8080 \
  --read-only --tmpfs /tmp:rw,noexec,nosuid,size=16m \
  --cap-drop ALL --security-opt no-new-privileges --memory 512m --cpus 0.5 \
  --env FeatureManagement__UseInMemoryDatabase=true \
  --env HealthChecks__CheckDapr=false financeservice-demo-hardening-chiseled
```

```bash
curl -fsS http://127.0.0.1:18087/health/live
curl -fsS http://127.0.0.1:18087/health/ready
curl -fsS http://127.0.0.1:18087/api/revenuereport/ByYear/2025
```

Press Ctrl-C in the first terminal to stop the container.
