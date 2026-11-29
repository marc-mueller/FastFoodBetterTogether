# Compare Finance runtime image sizes

From the repository root, build four targets using the same framework-dependent
Finance publish and the same builder platform.

```bash
bash demos/DockerDemos/02_ImageSize/run.sh
```

Each build prints its target, architecture and local image size in bytes.
Compare the four values within this run. Compressed registry transfer size and
startup time require separate measurements.

| Target | What it demonstrates |
| --- | --- |
| `base_standard` | Full ASP.NET runtime on Ubuntu |
| `base_alpine` | Alpine runtime with musl libc |
| `base_chiseled` | Minimal Ubuntu runtime without ICU or time-zone data |
| `base_chiseled_extra` | The runtime FastFood ships for Finance, including ICU and time-zone data |

The script starts the chiseled-extra image and checks both health endpoints and
the revenue API. The other three targets are build-and-size comparisons.
See the [FinanceService Dockerfile](../../../src/services/finance/FinanceService/Dockerfile).
