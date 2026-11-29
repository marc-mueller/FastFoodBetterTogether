# Optional registry cache

Caching defaults to **off**. Compose uses its ordinary local Docker cache; it does not require registry configuration.

For a local demo with an authenticated TLS registry:

```sh
docker login myregistry.example
FASTFOOD_CACHE_MODE=write \
FASTFOOD_CACHE_REF=myregistry.example/fastfood-cache:finance-linux-arm64-dotnet11-node26 \
  bash pipelines/scripts/build-local.sh financeservice
# Explicit disable:
FASTFOOD_CACHE_MODE=off bash pipelines/scripts/build-local.sh financeservice
```

Use the image/platform/toolchain boundary in the cache tag. The CI template includes the repository name, configured platforms, .NET SDK and Node versions. CI's cache repository is separate from candidate/release images. Trusted CI may write; PR code gets a different registry identity that cannot write trusted cache repositories. Registry permissions and protected connections, rather than only branch conditions, enforce that boundary.

`buildx.sh` passes explicit registry import/export flags. Exports use `mode=max,ignore-error=true`. A failed cached invocation is retried once without registry cache; a failed uncached build still fails. BuildKit may itself treat a failed import as a cache miss. Tests, scan, and signature gates are never disabled by cache fallback.

`mode=max` exports intermediate build layers, including source code, package restores, and test binaries. Read access to the cache must therefore be limited to people allowed to read the source. `.dockerignore` excludes local credentials, generated evidence, private keys, local configuration, host build output, and node modules. BuildKit secret mounts remain the only way to provide authenticated restore configuration. Never put secrets into build arguments, generated source, project files, or ordinary COPY inputs. A registry cache does not automatically persist mutable `RUN --mount=type=cache` contents; these Dockerfiles rely on ordinary restore layers instead.

## Disposable cross-builder demonstration

```sh
bash demos/RegistryCache/run.sh
# Optional result directory:
bash demos/RegistryCache/run.sh /tmp/fastfood-cache-observation
```

The script runs a small real .NET build, exports cache, removes its first builder, creates a fresh builder, proves cache import/reuse, changes only source, then stops its registry and proves the build still succeeds. Plain BuildKit logs and wall-clock timings are retained. Base-image downloads and builder startup are included; do not generalize fixture timings to FastFood release performance.

This works with the `docker-container` driver on Docker Desktop and Linux. The registry and both builders join a unique Docker network, and builders address the registry by its container DNS name. `localhost` inside a builder would refer to that builder, not the host. The host's ephemeral registry port binds only to `127.0.0.1`. HTTP is enabled only for the named fixture registry in those disposable builders' configuration; it never changes daemon or ACR TLS settings.

The cleanup trap removes exactly the registry, network, and two builders created by that invocation. If interrupted forcibly, inspect `docker ps -a`, `docker network ls`, and `docker buildx ls`, then remove only the printed `ff-cache-<id>` resources. Do not globally prune.

For a deliberate remote cache purge, resolve and review the **cache** tag, then delete only that cache manifest using your registry's tooling, for example:

```sh
oras resolve myregistry.example/fastfood-cache:finance-linux-arm64-dotnet11-node26
oras manifest delete --force myregistry.example/fastfood-cache@sha256:<reviewed-cache-digest>
```

Use a cache repository distinct from release repositories so targeted deletion cannot remove a release subject. Registry storage reclamation follows that registry's retention/garbage-collection policy.
