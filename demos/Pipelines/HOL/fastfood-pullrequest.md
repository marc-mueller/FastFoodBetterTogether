# Pull request environments with GitHub and Azure Pipelines

This lab uses GitHub pull requests, Azure Boards work items, and Azure Pipelines
builds/deployments. Complete the [Better Together setup](../../../pipelines/README.md)
first.

1. Create an Azure Boards work item with a description and a GitHub topic branch.
2. Change a service and open a GitHub PR to `main`, including `AB#<id>` in its
   description. Watch the Boards development link and GitHub status checks.
3. `pr-initialize` deploys a main-build baseline into `pr-<GitHub PR number>` and
   posts links for POS, Kitchen Monitor, and Customer Order Status. The affected
   service CI builds gated candidate images; its completion triggers CD.
4. CD derives the PR number from `resources.pipeline.CIBuild.sourceBranch`
   (`refs/pull/<number>/merge`). Completion-triggered runs do not use
   `System.PullRequest.*` for this. Staging/production likewise inspect the
   producer branch, preventing a PR completion from deploying to staging.
5. CD deploys exact candidate digests and executes Playwright tests. The status
   reporter maps the producer merge SHA to its tested PR head; an older run
   cannot approve a newer push. Try updating the PR while a run is in progress.
6. Edit the PR description to remove the `AB#` reference, observe the webhook's
   failed Boards check, then restore it. If you change only the work item in
   Boards, manually rerun `pr-workitemcheck` with the PR number.
7. Merge or close the PR. The GitHub `closed` webhook queues `pr-cleanup` from
   main. It validates the closed PR in GitHub, then removes its SQL database,
   runtime/deployment identities, and Kubernetes namespace. Verify those
   resources are gone. Manual cleanup accepts a closed PR number as a fallback.

See [container delivery](../../../docs/delivery/README.md) for the accompanying
image evidence, digest verification, registry isolation, and signing demos.
