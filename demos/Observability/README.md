# Observability training with Tempo

The local trace path is **FastFood/Dapr → OpenTelemetry Collector → Tempo →
Grafana Explore**. Metrics go to Prometheus and logs go to Loki. Both logs and
metric exemplars link to the `tempo-traces` datasource.

## Why monolithic Tempo

Tempo 3.1.1 runs as one process (`target: all`). It needs neither Cassandra nor
Kafka in this mode. That removes the database cluster overhead from a
Jaeger/Cassandra training deployment. It does not guarantee lower memory use
than every Jaeger deployment: the previous local Jaeger configuration already
used in-memory storage, and trace volume, retention, and queries still matter.

The Compose example caps Tempo at 512 MB, limits its temporary trace filesystem
to 256 MB, and retains blocks for one hour. Traces disappear when Tempo stops.
The metrics generator is intentionally disabled; application metrics still come
from the collector. These are small-workshop settings, not a production sizing
recommendation. For durable deployments use object storage; Tempo's distributed
mode also requires Kafka-compatible infrastructure.

References: [deployment modes](https://grafana.com/docs/tempo/latest/reference-tempo-architecture/deployment-modes/)
and [storage planning](https://grafana.com/docs/tempo/latest/set-up-for-tracing/setup-tempo/plan/).

## Start and verify locally

After the one-time certificate bootstrap described in the root README:

```bash
cd src
docker compose up --build -d --remove-orphans
docker compose ps
curl --fail http://127.0.0.1:3200/ready
cd ..
python3 demos/Observability/verify-tracing.py
```

`--remove-orphans` removes the old Jaeger container when migrating. It does not
remove volumes. The verification script sends one identifiable span through
OTLP/HTTP to the collector and polls Tempo for the resulting trace.

Open [Grafana Explore](https://grafana.localtest.me/grafana/explore), select
**Tempo**, and paste the printed trace ID. Or create an order in POS, then use
`{ resource.service.name = "OrderService" }` in the TraceQL editor. The query
sheet contains more [TraceQL, PromQL, and LogQL examples](ObservabilityDemoQueries.md).
There is no separate Tempo UI or `jaeger.localtest.me` endpoint.

## Small Kubernetes cluster exercise

Run `demos/Kubernetes/setup.sh` first, then:

```bash
bash demos/Kubernetes/observability/setup.sh
kubectl --context kind-fastfood-training -n fastfood-training get pods,pvc
kubectl --context kind-fastfood-training -n fastfood-training port-forward svc/grafana 3001:3000
```

Open [the workshop Grafana](http://localhost:3001/explore) and select Tempo.
In another terminal, forward the Finance service and make requests to generate
traces, as described in the Kubernetes workshop.

This optional overlay deploys one Tempo pod with a 2 GiB PVC, one trace-only
collector, and Grafana. It reuses the exact Tempo configuration from Compose.
The three pods request 320 MiB total memory and have a combined 1 GiB memory
limit, excluding the application and Kubernetes itself. A default StorageClass
is required (kind provides one). The script explicitly targets
`kind-fastfood-training` to avoid changing another cluster.

Logs remain in pod stdout and metrics export is disabled for this trace-only
exercise. Add Loki/Prometheus and their Grafana correlations when extending the
workshop. For larger or shared clusters, use object storage, authentication at
the ingress, and workload-specific sizing instead of the demo PVC configuration.

To check OTLP end-to-end in Kubernetes, forward `svc/otel-collector` port
`14318:4318` and `svc/tempo` port `13200:3200` in separate terminals, then run:

```bash
python3 demos/Observability/verify-tracing.py \
  --collector http://127.0.0.1:14318 --tempo http://127.0.0.1:13200
```

## Startup troubleshooting

Check `docker compose ps -a` and the failed service logs before deleting data.
If several services report **no space left on device**, inspect Docker Desktop's
disk usage; free host disk space alone does not enlarge Docker's disk.

```bash
docker system df
docker buildx prune --filter until=24h
docker image prune --all --filter until=24h
```

The prune commands request confirmation and remove unused cache/images. Keep
volumes unless intentionally resetting stored data. Increasing Docker Desktop's
disk allocation is another option.

A disk-full startup can leave RabbitMQ's `/var/lib/rabbitmq/.erlang.cookie`
empty, causing **Too short cookie string** on later starts. After freeing disk,
stop RabbitMQ and remove only an empty cookie, preserving its data volume:

```bash
cd src
docker compose stop rabbitmq
docker run --rm --network none --volumes-from "$(docker compose ps -a -q rabbitmq)" \
  --entrypoint sh rabbitmq:4.4.0-management -c \
  'cookie=/var/lib/rabbitmq/.erlang.cookie; if [ -f "$cookie" ] && [ ! -s "$cookie" ]; then rm "$cookie"; fi'
docker compose up -d rabbitmq
```

Do not remove a nonempty Erlang cookie from an existing cluster. RabbitMQ's
health check allows startup time, and Finance now waits for SQL Server readiness
before initializing its demo schema.

Image versions were checked against upstream releases and published container
tags on 2026-11-17. RabbitMQ uses `4.4.0-management`: server 4.4.1 was released,
but its official management container had not yet been published.
