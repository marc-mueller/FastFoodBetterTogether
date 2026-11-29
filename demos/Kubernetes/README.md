# Kubernetes workshop

For the full application, Dapr, Gateway API, observability and local delivery,
use the separate [standalone kind environment](local/README.md) via `./local-demo`
from the repository root. The introductory exercise below remains standalone.

This workshop takes the same Finance service used by the container labs and
runs it on a local, disposable `kind` cluster. It deliberately uses the
in-memory database and disables Dapr so the first Kubernetes exercises remain
focused. The full application and Dapr are introduced after the core workload
concepts are understood.

## Prerequisites

- Docker
- `kubectl`
- Helm
- `kind`
- .NET and container images can be downloaded from the internet

## 1. Build, load and deploy

```bash
./setup.sh
kubectl --namespace fastfood-training get pods,services
helm --namespace fastfood-training test financeservice
```

The setup script creates a namespace enforcing the Restricted Pod Security
Standard, builds the application image, loads it into kind, validates the Helm
chart, enables rollback-on-failure semantics for the installed Helm major, and
waits for workloads and migration Jobs.

## 2. Configuration and Secrets

Inspect the rendered configuration without sending it to a cluster:

```bash
helm template financeservice ../../src/services/finance/FinanceService/chart/financeservice \
  --namespace fastfood-training --values values.training.yaml
```

Production values use a credential-free Azure workload-identity connection
string. If a training variation needs a password-bearing connection string,
create `financeservice-database` out of band with
`../../infrastructure/create-runtime-secrets.sh`, set `database.existingSecret`,
and keep the value out of Helm release history.

## 3. Probes and self-healing

```bash
kubectl --namespace fastfood-training describe pod -l app.kubernetes.io/name=financeservice
kubectl --namespace fastfood-training delete pod -l app.kubernetes.io/name=financeservice --wait=false
kubectl --namespace fastfood-training rollout status deployment/financeservice
```

Compare `/health/live`, `/health/ready` and the startup probe. Liveness never
checks external dependencies; readiness does.

## 4. Resources, scheduling and scaling

```bash
kubectl --namespace fastfood-training top pods
kubectl --namespace fastfood-training get hpa
kubectl --namespace fastfood-training get poddisruptionbudget
```

Enable autoscaling only when metrics-server is installed. Discuss how CPU HPA
depends on requests and why Dapr sidecar requests are also declared.

## 5. Security and network policy

```bash
kubectl --namespace fastfood-training auth can-i --list \
  --as=system:serviceaccount:fastfood-training:financeservice
kubectl --namespace fastfood-training get networkpolicy -o yaml
kubectl --namespace fastfood-training get pod -o jsonpath='{range .items[*]}{.spec.containers[*].securityContext}{"\n"}{end}'
```

The application runs non-root with a read-only root filesystem, RuntimeDefault
seccomp, no added capabilities, no privilege escalation, and no automatically
mounted API token.

For the Azure SQL deployment, Microsoft Entra Workload Identity injects a
separate, audience-bound federation token into FinanceService. The database
migration waiter receives only a short-lived Kubernetes API token and only in
its init container; the application container cannot use that token to call
Kubernetes.

## 6. Rollouts and rollback

```bash
kubectl --namespace fastfood-training set image deployment/financeservice \
  financeservice=fastfood/financeservice:does-not-exist
kubectl --namespace fastfood-training rollout status deployment/financeservice --timeout=30s || true
kubectl --namespace fastfood-training rollout undo deployment/financeservice
```

## 7. Dapr and observability

Install Dapr in a separate module, set `dapr.io/enabled: "true"`, remove
`HealthChecks__CheckDapr=false`, and verify that readiness uses Dapr's outbound
health endpoint. Continue with `../Observability/ObservabilityDemoQueries.md`.

## Cleanup

```bash
./cleanup.sh
```

## Optional: distributed tracing on a small cluster

The [Tempo exercise](../Observability/README.md#small-kubernetes-cluster-exercise)
adds monolithic Tempo, a trace-only collector, and Grafana to the disposable
training cluster. It uses a PVC instead of Cassandra or Kafka and reuses the
local Tempo configuration.

The setup, observability setup, and cleanup scripts accept an explicit context:

```sh
./demos/Kubernetes/setup.sh --cluster fastfood-training --context kind-fastfood-training
./demos/Kubernetes/observability/setup.sh --context kind-fastfood-training
./demos/Kubernetes/cleanup.sh --context kind-fastfood-training
```

The original no-argument invocation still targets `fastfood-training` / `kind-fastfood-training`. Existing context aliases must point at that kind cluster and its endpoint. Incompatible inputs fail before building, loading images, or mutating Kubernetes. Every kubectl/Helm cluster operation uses the selected context. A temporary kubeconfig prevents cluster creation, alias handling, or cleanup from changing your global current context—even when the training cluster already exists and another context is selected.
