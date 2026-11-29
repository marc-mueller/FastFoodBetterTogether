# FastFood Better Together pipelines

This repository keeps application code and pull requests in GitHub, work items in
Azure Boards, and builds/releases in Azure Pipelines. The application, local demos,
container delivery tooling, and charts were synchronized from the original
FastFood repository's committed `main` at **63d0b71**. Uncommitted changes in that
repository were not included.

## Developer workflow

1. Create an Azure Boards work item with a meaningful description, then create a
   GitHub branch for the change.
2. Open a GitHub PR targeting `main` or `release/*`. Put `AB#123` in the PR
   description (using the real ID), or `Fixes AB#123` to complete it on merge.
3. Azure Pipelines builds affected services. Shared code, SDK, test, and pipeline
   changes trigger the relevant builds too. GitHub runs CodeQL and Dependabot.
4. `pr-initialize` creates the baseline `pr-<number>` environment and posts its
   three frontend URLs to the GitHub PR. Successful service CI runs trigger CD,
   deploy the candidate image digests, and run the Playwright system tests.
5. GitHub receives service-specific security and deployment statuses. Status
   reporting resolves the tested merge commit's head parent and skips stale runs
   after a new PR push. PR build versions use the PR number and Azure build ID;
   rebases and force-pushes cannot reuse versions based on commit count.
6. Merging builds and deploys `main` through staging and production. Closing or
   merging a PR triggers cleanup of its namespace, Finance SQL database, and both
   managed identities. Cleanup confirms the PR is closed using the GitHub API.

Azure Boards references are checked against the current Azure DevOps project via
its work-item REST API. Missing references, inaccessible items, and empty
(including empty HTML) descriptions fail the check. The GitHub PR description is
the linking contract; title-only references and links added solely from Boards
are not inputs to this check. Editing the GitHub PR description triggers a fresh
check through the webhook below. After editing only a work item's description in
Boards, rerun `pr-workitemcheck` with its `pullRequestNumber` parameter.

## One-time setup or upgrade

Repository changes do not provision or modify your GitHub/Azure accounts.
Existing pipeline definitions continue to use their YAML paths. Review the
following configuration before the first cloud run:

- Install/authorize the **Azure Pipelines** GitHub app for this repository and
  connect the repository to this project's **Azure Boards** GitHub integration.
- Keep the custom [`GetGitHubToken@1` extension](../azure-devops-extension/README.md)
  installed. The feedback service connection is `marc-mueller`, configured in
  `config/var-commonvariables.yml`. It needs repository/PR read access, commit
  status writes, and PR comment writes. Branch-protection setup additionally
  needs repository administration permission. Missing tokens fail the task.
- Give the pipeline build identity access to read work items in the Boards
  project. `System.AccessToken` is used only for Azure DevOps, never for GitHub.
- Review the inherited agent pools, `fastfood-releasesecrets` variable group,
  Kubernetes connection, registry identities, and signing configuration in
  [`docs/delivery/aksdemo-setup.md`](../docs/delivery/aksdemo-setup.md). That document
  records setup for the original repository; authorize this repository's
  pipelines separately. Build containers use `fastfood-registry-reader`; PR
  publishers use `fastfood-pr-publisher`; trusted builds use
  `fastfood-build-publisher`. Worker-image publication keeps `4taksDemoAcr`.
- Rebuild **both** worker images using
  `infrastructure/BuildEnvironment/buildanddeploybuildenvimage.yml` for SDK
  `11.0.100`, including the matching Playwright worker. Run each main CI pipeline
  to seed current chart, image metadata, and system-test artifacts before PRs.
- Use `setup-pipelines.yml` for missing definitions, including `sec-nightly`,
  `demo-sign-pr`, and `setup-github-branchprotection`. It defaults to GitHub and
  preserves the existing pipeline-creation service connection ID; change that
  parameter if your connection differs. Retire the old `pr-securityscan`
  definition: service CI now performs these scans. `setup-branchpolicies.yml`
  only points users to the GitHub setup; it does not configure Azure Repos.

### GitHub PR event webhook

Create an **Incoming Webhook** service connection in Azure DevOps with connection
name `FastfoodGitHubPREventsConnection` and webhook name `fastfoodGitHubPrEvents`.
Set a shared secret and HTTP header `X-Hub-Signature`. Authorize it for
`pr-cleanup` and `pr-workitemcheck`.

In GitHub repository Settings → Webhooks, create a webhook with:

- URL: `https://dev.azure.com/<organization>/_apis/public/distributedtask/webhooks/fastfoodGitHubPrEvents?api-version=6.0-preview`
- Content type: `application/json`
- The same shared secret, and **Pull requests** events.

The YAML filters match `marc-mueller/FastFoodBetterTogether`; update both filters
if the repository moves. Closed events drive cleanup, while edited/open PR
events refresh the Boards check. Set each webhook pipeline's default branch to
`refs/heads/main` so it uses trusted default-branch YAML. Cleanup can also be run
manually from `main` with `pullRequestNumber`; open PRs are rejected. PR validation
triggers alone do not deliver close events.

### GitHub branch protection and security

Run `setup-github-branchprotection` after reviewing its parameters. By default it
requires a review and `fastfood-wi-content-check`, which runs for every PR. The
service CI, security, and deployment statuses are path-filtered; requiring every
service's status on every PR would block unrelated changes. Add required checks
appropriate to your repository's rules, using their actual reported context
names. Service security contexts are `fastfood-security-scan-<service>` and UI
verification contexts are `pr-deployment-<service>`.

CodeQL stays in `.github/workflows/codeql.yml` for C# and JavaScript/TypeScript,
using `build-mode: none`; the .NET build/test gates remain in Azure Pipelines.
Dependabot configuration is retained. Azure Repos-specific Advanced Security
CodeQL/dependency/SARIF publication tasks are disabled in the shared Azure
security template. Trivy, license checks, raw security report artifacts, test
evidence, SBOM/provenance, digest verification, and image signing remain enabled
as configured by upstream. Trusted images require signing; ordinary PR images
remain unsigned in `pr/*`, with the separate approved signing-demo pipeline.

## Local verification

Use Python 3.10+ with the pinned requirements:

```sh
dotnet restore src/FastFoodDelivery.sln --locked-mode
dotnet build src/FastFoodDelivery.sln -c Release --no-restore
dotnet test --test-modules '**/bin/Release/net11.0/*.Unit.Tests.dll' --root-directory src --minimum-expected-tests 1
dotnet build src/build/Evidence/Evidence.csproj -c Release
python3 -m venv /tmp/fastfood-tests
/tmp/fastfood-tests/bin/pip install -r pipelines/scripts/requirements.txt
/tmp/fastfood-tests/bin/python -m unittest discover -s tests/delivery -v
PYTHON=/tmp/fastfood-tests/bin/python bash pipelines/validate-github-migration.sh
helm lint src/chart/fastfood --with-subcharts
docker compose -f src/docker-compose.yml config --quiet
```

In each of the three frontend `clientapp` directories, run `npm ci`, `npm test`,
and `npm run build`. Full PR deployment and browser system tests require the
configured Azure/GitHub services and a running application.

Official integration references:
[GitHub repositories in Azure Pipelines](https://learn.microsoft.com/en-us/azure/devops/pipelines/repos/github),
[Azure Boards links from GitHub](https://learn.microsoft.com/en-us/azure/devops/boards/github/link-to-from-github),
[incoming webhook resources](https://learn.microsoft.com/en-us/azure/devops/pipelines/process/resources#webhooks-resource),
[CodeQL build modes](https://docs.github.com/en/code-security/reference/code-scanning/codeql/build-options-for-compiled-languages).
