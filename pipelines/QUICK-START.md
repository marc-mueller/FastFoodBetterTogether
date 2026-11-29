# Better Together quick start

1. Follow the [one-time setup](README.md#one-time-setup-or-upgrade), including the
   existing GitHub/registry connections and new build workers. The PR webhook
   and image signing are optional additions.
2. Seed current main-build artifacts for all services and target infrastructure.
3. Open a GitHub PR with a real `AB#<id>` in its description. Verify the linked
   Azure Boards item has a description.
4. Follow Azure Pipelines CI/CD and the frontend links posted to the PR. Review
   GitHub CodeQL, work-item, service-security, and deployment results.
5. Merge or close the PR, run `pr-cleanup` with its PR number, and verify it removes its namespace,
   SQL database, and managed identities.

For the full workflow, status-check choices, and local validation commands, see
[the pipeline guide](README.md).
