# References and dependencies

Read-only behavioral references inspected for this implementation:

- ProAuth.Core-2960-refimplfixes at `3969d660caf958f7955f4dc18a8d27d2a564a100`: container-signing operating guidance and container evidence behavior.
- Pipelines at `a9b58e01ccad5bebb87d0fd32cfbe9f963c07937`: local/shared build and Notation template contracts.

ProAuth's checkout carries a proprietary licence; the Pipelines checkout did not provide a general reuse licence. No helper source, project identity, certificate, service connection, resource ID, package reference, or external template was copied from either reference. FastFood's small collectors, gates, scripts, and configuration are authored locally against public tool interfaces. Neither checkout is a build, test, or deployment dependency. The training slides are intentionally not modified.

Runtime/tool dependencies are normal public distributions and services: .NET 11 SDK/runtime, Node/Vitest already pinned by this repository, Docker/BuildKit, Helm/kubectl/kind, Python 3 and PyYAML 6.0.3, Notation 1.3.2, Azure Key Vault plugin 1.2.1, ORAS 1.3.0, Trivy 0.76.2, Azure CLI, ACR, Key Vault, and Azure DevOps. Notation/ORAS/Trivy and the Key Vault plugin use pinned upstream SHA-256 checksums. Re-review upstream release notes and checksums when upgrading. Existing application/base-image licensing is unchanged; public tool distributions retain their upstream licences.

Primary documentation consulted:

- [Docker registry cache](https://docs.docker.com/build/cache/backends/registry/) and [cache modes](https://docs.docker.com/build/cache/backends/).
- [BuildKit attestation storage](https://docs.docker.com/build/metadata/attestations/attestation-storage/), [SBOM](https://docs.docker.com/build/metadata/attestations/sbom/), and [provenance](https://docs.docker.com/build/metadata/attestations/slsa-provenance/).
- [Notation trust policy specification](https://github.com/notaryproject/specifications/blob/main/specs/trust-store-trust-policy.md).
- [Azure Notation and non-exportable Key Vault certificate tutorial](https://learn.microsoft.com/en-us/azure/container-registry/container-registry-tutorial-sign-build-push).
- [Key Vault plugin configuration](https://github.com/Azure/notation-azure-kv/blob/main/docs/plugin-config.md).
- [AzureCLI@3](https://learn.microsoft.com/en-us/azure/devops/pipelines/tasks/reference/azure-cli-v3?view=azure-pipelines) and [pipeline resource producer metadata](https://learn.microsoft.com/en-us/azure/devops/pipelines/process/resources?view=azure-devops).
- [Key Vault data permissions](https://learn.microsoft.com/en-us/azure/role-based-access-control/permissions/security).
- [kind kubeconfig handling](https://kind.sigs.k8s.io/docs/user/quick-start/).
