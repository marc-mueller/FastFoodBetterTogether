---
applyTo: "**/Dockerfile"
---

# Dockerfile Guidelines

## Runtime and build images

Use .NET SDK `11.0.100` and ASP.NET runtime `11.0.0`. Service runtime images
use `11.0.0-resolute-chiseled-extra`; the database CLI uses the full runtime
image for its native dependencies. Frontend builds use Node.js
`26.13.1-bookworm-slim`. Keep Dockerfile defaults aligned with
`pipelines/config/var-commonvariables.yml` and both `global.json` files.

The general CI worker uses Ubuntu Resolute, including its Azure CLI apt feed.
The Playwright worker uses the browser image matching the exact versions of
`Microsoft.Playwright` and `Microsoft.Playwright.Xunit.v3` in the UI test project.
Both workers install PowerShell 7.7, which runs on .NET 11.

## Service build pattern

Use the existing service Dockerfiles as templates:

1. Create the runtime base, set `WORKDIR /app`, expose port 8080, and use `$APP_UID`.
2. Copy `Directory.Build.props`, project files, and their `packages.lock.json`
   files before restoring with locked mode enabled. Include referenced projects
   and the service's unit tests.
3. Copy source and publish once with `--no-restore`. Build the unit tests.
4. Run tests in a `test` stage with Microsoft.Testing.Platform:

   ```dockerfile
   RUN dotnet test --project services/order/OrderService.Unit.Tests/OrderService.Unit.Tests.csproj \
       --no-build -c Release --results-directory /testresults \
       --report-trx --report-trx-filename=test_results_orderservice.trx \
       --coverlet --coverlet-file-prefix=orderservice --coverlet-output-format=cobertura
   ```

5. Export evidence through a `FROM scratch AS test-results` stage that copies
   `/testresults`. CI uses BuildKit's local output for this target.
6. Inherit the publish stage from the tested stage, then copy only the published
   application into the final runtime image.

NuGet and npm credentials use BuildKit secrets, never image layers or build args.

## Frontend services

Copy `package.json` and `package-lock.json` into a Node dependency stage and run
`npm ci`. After copying the client source, run `npm run lint`, `npm test`, and
`npm run build` in dependent stages. Copy `dist` into the final ASP.NET image's
`/app/wwwroot`. Keep builds gated on both backend and frontend tests.

## Build context and commands

Application Dockerfiles use `src/` as the build context, with `common/` and
`services/` paths relative to that directory. From the repository root:

```bash
docker build -f src/services/order/OrderService/Dockerfile -t orderservice src
docker build -f src/services/order/OrderService/Dockerfile \
  --target test-results --output type=local,dest=./testresults src
cd src && docker compose build
```

Docker training labs also use `src/` as context; follow each lab's `run.sh`.
Build-environment Dockerfiles are separate CI worker images and intentionally
retain their root default for Azure Pipelines initialization.
