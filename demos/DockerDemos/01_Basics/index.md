# Docker basics

These four labs build the same Finance service while progressively improving
the image. Run the commands from the repository root. Each script checks liveness,
readiness and the revenue API under the Finance runtime restrictions.

## 1. Publish on the host, copy into a runtime image

```bash
bash demos/DockerDemos/01_Basics/01_CompileAndCopyToContainer/run.sh
```

The script selects the SDK from `src/global.json`, restores with `--locked-mode`,
and publishes with `--no-restore`. Only the published files enter the Docker
build context. This first exercise requires the SDK on the host.

## 2. Build inside the container

```bash
bash demos/DockerDemos/01_Basics/02_BuildAndRunInContainer/run.sh
```

This single-stage image still contains the SDK, build tools and source. Compare
its size with the multi-stage image below.

## 3. Multi-stage build

```bash
bash demos/DockerDemos/01_Basics/03_Multistage/run.sh
```

Only published output crosses into the ASP.NET runtime stage. The SDK, source,
NuGet cache, and test tools do not ship in the final image.

## 4. Restore-layer caching

```bash
bash demos/DockerDemos/01_Basics/04_Caching/run.sh
```

Project metadata is copied before source, and the restore uses a BuildKit cache
mount. Run the cache experiment from the repository root.

```bash
bash demos/DockerDemos/run.sh build
```

Look for a cached restore and publish on the repeated build. A source-only
change in a temporary copy reuses restore and reruns publish. The service
Dockerfile uses the same metadata-first ordering. The separate
[registry cache walkthrough](../../../docs/delivery/cache.md) covers reuse across builders.

For a foreground run with the runtime flags and individual HTTP requests, see
[Inspect the running service](../04_Hardening/index.md#inspect-the-running-service).
