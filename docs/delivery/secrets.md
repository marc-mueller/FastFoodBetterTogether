# Helm Secret modes

Finance supports an existing database Secret with a configurable key:

```yaml
database:
  useInMemoryDatabase: false
  existingSecret: fastfood-finance
  existingSecretKey: connection-string
  createSecret: false
  connectionString: ""
```

Both the application and migration Job reference that name/key. The chart does not create or adopt the Secret. For a convenient standalone demonstration:

```yaml
database:
  useInMemoryDatabase: false
  existingSecret: ""
  existingSecretKey: ConnectionStrings__FinanceDatabase
  createSecret: true
  connectionString: "Server=...;Database=...;User Id=...;Password=..."
```

This creates the backward-compatible `financeservice-database` Secret and both workloads use `secretKeyRef`. Existing direct credential-free connection strings for workload identity remain supported with `createSecret:false`, `existingSecret:""`. In-memory mode remains the chart default. Conflicting existing/create/direct settings, missing keys, empty create values, and SQL configuration combined with in-memory mode are rejected.

Dapr's Redis component settings are nested under `dapr` in the source chart, and `daprenv.dapr` in the umbrella chart:

```yaml
daprenv:
  dapr:
    redisHost: redis.example:6379
    existingRedisSecret: fastfood-redis
    existingRedisSecretKey: password
    createRedisSecret: false
    redisPassword: ""
```

The pub/sub and state-store components use the same selected Secret/key. To retain the easy demo, leave `existingRedisSecret` empty and use `createRedisSecret:true` with `redisPassword`. The legacy default is `createRedisSecret:true`; an existing name takes precedence over that default and suppresses creation entirely. An existing name plus an inline password, missing key, or neither create nor existing mode is rejected.

Chart-created Secrets are a demo convenience, not an external secret-management system. Helm stores supplied values and rendered Secret data in its release history; base64 encoding does not provide confidentiality. Limit access to Helm release Secrets, use protected values handling, and prefer pre-existing Secrets for real credentials. Workload identity connection metadata may stay credential-free.

Other service charts already accept named/keyed environment Secret references through their `secrets` values. They do not create those Secrets.

Refresh local bundled chart dependencies without registry access:

```sh
python3 pipelines/scripts/package-charts.py
```

The packager uses sorted files, normalized modes/ownership, and zero tar/gzip timestamps. It rebuilds the Order actor dependency before packaging Order into the umbrella chart. Run `tests/delivery/test_charts.py` via the quick-start test command to validate source and packaged Secret modes and byte-for-byte package reproducibility. No remote chart repository is required.
