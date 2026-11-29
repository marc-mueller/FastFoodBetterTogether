# aksDemo signing setup — 2026-11-17

This records the authorized cloud setup following the local implementation. It does not assert that an Azure CI/CD run has passed.

## Created and read back

- Subscription `82d445a5-0bf3-454a-804b-2fd0286650c2`, resource group `aksDemo`, West Europe.
- Key Vault `ff-aksdemo-sign-82d445a5`: **Standard**, RBAC enabled, 90-day retention and purge protection. No Managed HSM, Premium SKU, private endpoint or new NAT gateway.
- Two self-signed, non-exportable software RSA-2048 certificates, expiring **2027-11-17**. Their public PEM files and versioned key IDs are in this repository. Private keys were neither downloaded nor placed in pipeline variables.
- Managed identities `fastfood-container-signing` and `fastfood-pr-demo-signing`. Each can read its own public key/certificate and remotely sign with its own key. Role assignments are on the corresponding key and certificate objects; neither identity receives deployment, secret-read, vault-administration or registry-administration permissions.
- Matching Azure DevOps federated connections use the issuer and subject actually returned by Azure DevOps. No client secret or new PAT was created.
- The release signer is authorized only for the six service CI definitions and protected `main`/`release/*` branches.
- The PR demo signer is authorized only for [demo-sign-pr, definition 208](https://dev.azure.com/4tecture-demo/k8sDemo/_build?definitionId=208), running from protected `main`, with an external approval check assigned to Marc Müller. Open pipeline access is disabled on both connections.

Public resource IDs, federation claims and expiration dates are recorded in `infrastructure/Signing/aksdemo-state.json`. The setup command's temporary operator certificate-management role was removed. An operator-only remote-sign probe returned 403; it does **not** prove the federated pipeline signing path. No pipeline was queued, no image pushed, and no workload deployed.

Standard software keys avoid the dedicated-HSM and additional networking costs. Charges still depend on operations and certificate renewal; see [Key Vault pricing](https://azure.microsoft.com/en-us/pricing/details/key-vault/). No fixed monthly estimate is claimed.

## Approved network configuration

After explicit user approval on 2026-11-17, the new vault uses its public endpoint with firewall default **Allow**. TLS, Entra authentication, key-scoped RBAC, non-exportability and purge protection remain enabled. Authenticated requests can originate from any network; anonymous access is not enabled. Readback verified the network and RBAC settings. The setup operator's certificate-read request is now rejected by RBAC after removal of its temporary provisioning role.

The existing `DemoMDP` pool has no configured static egress and keeps agents for seven days. It also has an ambient managed identity. FastFood's local pool configuration now selects disposable Microsoft-hosted Ubuntu agents, so untrusted PR jobs do not share those workers with signing jobs. This change has not been published or exercised in Azure; hosted parallel-job entitlement must be available.

No static egress, NAT gateway or private endpoint was provisioned. A future switch back to firewall default `Deny` needs reviewed stable signing-agent egress first. The old setup workstation `/32` rule remains recorded but is redundant while the default is `Allow`. See [Managed DevOps Pools networking](https://learn.microsoft.com/en-us/azure/devops/managed-devops-pools/configure-networking) before choosing a paid networking alternative.

## Scoped registry connections applied and verified

After explicit user approval, `python3 infrastructure/Signing/configure-registry.py --apply` created four 180-day scoped-token connections. Credentials passed directly from memory into encrypted DevOps endpoint storage and were not logged or written to the repository. Their current passwords expire **2027-05-16**; rotate them before that date. Scope-map readback matched the exact intended permissions, and open pipeline access is disabled on every connection.

| Connection | Registry permissions |
| --- | --- |
| `fastfood-registry-reader` | Read the eight application repositories, `pr/*`, two worker repositories and `buildcache`; no writes. |
| `fastfood-pr-publisher` | Read/write `pr/*`; read workers/cache; cannot write release repositories or trusted cache. |
| `fastfood-build-publisher` | Read/write the eight application repositories and `buildcache`; read workers; trusted branch check. |
| `fastfood-pr-demo-publisher` | Read/write `pr/*`; read workers; only the protected main-branch signing demo pipeline. |

The old broad `4taksDemoAcr` grant was removed from FastFood runtime pipelines. Readback confirmed the remaining authorized definitions are `7, 8, 21, 24, 65, 177`, preserving the worker-image publisher (`177`) and unrelated demos. The ACR tier, authorization mode, admin setting and stored images were not changed. Trusted writer branch checks were also read back successfully. Public connection IDs and credential expiration metadata are recorded in `infrastructure/Signing/aksdemo-registry-state.json`.

Publish the reviewed local pipeline changes before running FastFood again: older YAML that still references `4taksDemoAcr` no longer has that broad grant. No image push or attempted push was used to validate these settings; validation inspected scope maps and protected-resource configuration.

## PR deployment prerequisites found during inspection

Neither `fastfood-buildenv:11.0.100` nor `fastfood-buildenv-playwright:11.0.100` currently exists in ACR. Publish the reviewed repository changes and run the existing `buildanddeploybuildenvimage` pipeline (definition `177`) before application CI/CD. Its YAML explicitly retains `4taksDemoAcr`; the new application publisher intentionally cannot overwrite worker images. Keep this privileged worker pipeline restricted to trusted maintainers and reviewed code. No worker build or image push was performed by this task.

The requested `fastfood-pr-deployment` connection and `fastfood-pr-releasesecrets` group do not yet exist. The existing `cicd/deployment-sa` has release bindings in **staging and prod**, as well as PR namespace lifecycle permissions. Renaming or copying its connection would not isolate PR access. A dedicated PR service account, matching namespace guardrails and a separately scoped connection are required before enabling the untrusted PR CD path.

Finance's PR initializer and CD also provision SQL databases and workload identities through the existing broad `Microsoft Azure Sponsorship` connection. These operations must stay behind trusted infrastructure orchestration or separately scoped, reviewed permissions. Do not put that broad connection into a new PR variable group: it could otherwise modify the new signing identities in the same resource group. Existing staging/prod credentials, variable groups, cluster RBAC and the other demos were left unchanged.

On 2026-11-18, the demo owner selected the existing bindings used on `main` for PR initialization, CD and cleanup. Azure DevOps already authorizes the relevant definitions for `fastfood-releasesecrets` and `k8sdemo-deployment`. These shared permissions require trusted PR code. The PR-only resources described above are an isolation option for a future infrastructure change.

## Running the separately approved signing demo

The network and scoped registry setup are configured. To exercise signing:

1. Publish the reviewed changes yourself, then build/publish the missing worker images with definition `177`. The signing-demo YAML and helper must be available on protected `main` before using its signing connection; the candidate application changes can remain in a PR. No commit or push was performed by this task.
2. Run a normal PR CI successfully. PR CI remains unsigned and cannot access either signing connection.
3. Manually run `demo-sign-pr` from `main`, selecting a service and that exact successful PR CI run ID. Approve the dedicated resource check after reviewing the run, commit and intended subjects.
4. The trusted pipeline downloads artifacts as data, checks the producer/run/repository/PR identity, validates test evidence using the trusted gate, re-reads registry attestations, rescans immutable digests and signs/verifies with the **PR-only** certificate. It includes actors and the Finance migration image when applicable. It executes no PR scripts or containers, changes no release tags and performs no deployment.
5. Inspect `pr-signing-demo-evidence`. Ordinary PR CD still explicitly selects verification `off`; the demonstration does not silently alter that mode or promote a PR image to a trusted release.

The demo uses a different trust identity and exact `pr/<image>` scopes. Its signatures do not satisfy the production trust policy. Finance's third-party migration waiter is not a product of the selected PR CI run; required Finance deployment still needs the separate waiter trust described in [signing.md](signing.md).

## Local verification and maintenance

All **45** delivery regression tests passed after this setup, including rejection of failed/wrong-repository/wrong-pipeline/non-PR candidate runs, separation of PR/release trust, and the worker-publication credential selection. Public certificate subjects, fingerprints and expiration dates were inspected during provisioning. Readback confirmed signing and registry-writer branch checks, approver identity, pipeline allowlists, ACR scope maps, credential expiry, and public-endpoint/RBAC configuration. These checks do not substitute for a real federated signing run or an actual registry push-denial test.

Setup scripts explicitly target the demo subscription/project, preserve shell defaults, do not queue pipelines, and reject conflicting existing resource definitions. Re-running vault provisioning does not rotate an existing certificate. Read the rotation procedure in [signing.md](signing.md) before changing a key version. The notification policy is configured, but a monitored vault contact and backup maintainer still need to be assigned; the setup did not guess a mailbox.
