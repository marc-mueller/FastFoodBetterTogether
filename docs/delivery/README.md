# Container delivery quick start

Normal development is unchanged:

```sh
cd src
docker compose up --build
docker compose down
```

From the repository root, build one image and keep its test evidence even when tests fail:

```sh
bash pipelines/scripts/build-local.sh financeservice
bash pipelines/scripts/build-local.sh orderservice-actors
bash pipelines/scripts/build-local.sh frontendselfservicepos
bash pipelines/scripts/build-local.sh financeservice-dbdeployment
```

The helper loads `fastfood/<image>:local`; it does not publish images. Every invocation gets a new evidence run ID. Evidence goes into `output/container-evidence/<image>/<run>/`. The existing `src/BuildAndPushDockerImages.ps1` wraps the same helper for all images (despite its historical filename, it does not push). Bash, Python 3, and Docker Buildx are required. Ordinary Docker/Compose builds require only Docker.

The seven application Dockerfiles collect all expected .NET suites, plus Vue/Vitest tests and lint where applicable. `test-results` is a scratch export. `test-gate` validates suite identity, original process status, completion, nonzero and consistent test counts, test results, and .NET Cobertura coverage. The final runtime image depends on that gate. CI gives collection and final builds the same producer/attempt nonce; compilation remains reusable while tests rerun. Migration builds compile the SQL project and CLI; they do not invent a unit suite.

```sh
# Raw evidence is exportable even if a suite fails.
docker buildx build -f src/services/finance/FinanceService/Dockerfile \
  --target test-results --build-arg EVIDENCE_RUN_ID=my-run \
  --output type=local,dest=output/my-run src
# This exits nonzero if that run failed.
docker buildx build -f src/services/finance/FinanceService/Dockerfile \
  --target final --build-arg EVIDENCE_RUN_ID=my-run src
```

Run the delivery regression tests:

```sh
dotnet build src/build/Evidence/Evidence.csproj -c Release
python3 -m venv /tmp/fastfood-delivery-tests
/tmp/fastfood-delivery-tests/bin/pip install -r pipelines/scripts/requirements.txt
/tmp/fastfood-delivery-tests/bin/python -m unittest discover -s tests/delivery -v
bash tests/delivery/failed-container.sh
bash tests/delivery/notation-fixture.sh
bash tests/delivery/attestation-fixture.sh
bash tests/delivery/compose-smoke.sh
bash demos/RegistryCache/run.sh
```

The container fixtures use unique temporary directories and registry/builder names. Cleanup removes only their own resources. Never use global Docker prune as part of these exercises.

See [pipeline configuration](pipelines.md), [Azure signing setup](signing.md), [registry caching](cache.md), [Helm Secrets](secrets.md), and [validation record](validation.md). [Reference and dependency notes](references.md) document repository independence.

The subsequently authorized Azure configuration and remaining approvals are recorded in [aksDemo setup](aksdemo-setup.md), including the separate manually approved PR signing demonstration.
