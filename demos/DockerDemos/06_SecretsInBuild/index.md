# Mount a NuGet configuration during restore

Run the lab from the repository root.

```bash
bash demos/DockerDemos/06_SecretsInBuild/run.sh
```

The [sample configuration](secretnugetcredentials.config) selects the public
NuGet feed. The script passes the file as the BuildKit secret `nugetconfig`.
The restore instruction reads it at `/run/secrets/nugetconfig` and uses locked
mode. Publish reuses the restore, and the runtime image receives only the
published application. The script starts Finance and checks both probes and
the revenue API.

To use your own feed, set `NUGET_CONFIG_FILE` to a NuGet configuration outside
`src/`. Keep credentials in the mounted file and shell tracing disabled.

To observe the required mount, omit the secret and force BuildKit to execute
the restore again. Expect this command to fail with a missing `nugetconfig` secret.

```bash
docker buildx build --no-cache-filter build --target build \
  --file demos/DockerDemos/06_SecretsInBuild/Dockerfile src
```

The [FinanceService Dockerfile](../../../src/services/finance/FinanceService/Dockerfile)
makes the same secret optional. Its public-feed restore works with the default
NuGet configuration.
