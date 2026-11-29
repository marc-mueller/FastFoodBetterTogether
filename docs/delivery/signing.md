# FastFood Notation setup

The initial local implementation created no Azure resources. The subsequent authorized [aksDemo setup](aksdemo-setup.md) created the demo vault, non-exportable certificates and protected federated connections. That setup record distinguishes completed configuration from the remaining network, registry and PR deployment prerequisites. No image was pushed and no cloud deployment was performed.

The release owner is the **FastFood demo maintainer**. Before activation, assign a named backup maintainer and a monitored certificate-expiry mailbox. This demo has its own signing identity: `CN=FastFood Container Signing,O=FastFood Demo,ST=Zurich,C=CH`. No reference-project key, certificate, identity, connection, or resource ID is reused.

## Smallest Azure sign/verify demonstration

Use a reviewed dedicated signing resource group/vault and a federated Azure DevOps ARM connection named `fastfood-container-signing`. The following is a setup recipe to review and execute after authorization; placeholders must be supplied for your environment.

1. Provision a dedicated Azure Key Vault with RBAC authorization, soft delete and purge protection. Use the organization's network access policy. Do not put the signing identity in a build container or grant it deployment rights. Create the WIF connection with only the intended pipeline allowlist and trusted branch/resource checks; do not enable access for all pipelines.

   For a new demo vault using reviewed static egress addresses, the operator can use this recipe after authorization. Set the subscription, location, dedicated resource group, globally unique vault name, and operator/agent public IPv4 CIDRs first. For private-endpoint environments, use the organization's existing provisioning instead.

   ```sh
   az group create --subscription "$FASTFOOD_SUBSCRIPTION" \
     --name "$FASTFOOD_SIGNING_RESOURCE_GROUP" --location "$FASTFOOD_LOCATION"
   az keyvault create --subscription "$FASTFOOD_SUBSCRIPTION" \
     --resource-group "$FASTFOOD_SIGNING_RESOURCE_GROUP" \
     --name "$FASTFOOD_SIGNING_VAULT" --location "$FASTFOOD_LOCATION" \
     --enable-rbac-authorization true --enable-purge-protection true \
     --retention-days 90 --default-action Deny --bypass None
   az keyvault network-rule add --subscription "$FASTFOOD_SUBSCRIPTION" \
     --resource-group "$FASTFOOD_SIGNING_RESOURCE_GROUP" --name "$FASTFOOD_SIGNING_VAULT" \
     --ip-address "$FASTFOOD_OPERATOR_EGRESS_CIDR" "$FASTFOOD_AGENT_EGRESS_CIDR"
   FASTFOOD_SIGNING_VAULT_RESOURCE_ID="$(az keyvault show \
     --subscription "$FASTFOOD_SUBSCRIPTION" --resource-group "$FASTFOOD_SIGNING_RESOURCE_GROUP" \
     --name "$FASTFOOD_SIGNING_VAULT" --query id -o tsv)"
   ```

   The provisioning operator also needs certificate-management data-plane permissions, separately from the restricted signer role below. These commands follow the [Key Vault CLI](https://learn.microsoft.com/en-us/cli/azure/keyvault) and [network-rule CLI](https://learn.microsoft.com/en-us/cli/azure/keyvault/network-rule); purge protection persists for the configured retention period.
2. Create the FastFood certificate **inside** the vault with the checked-in non-exportable policy:

   ```sh
   az keyvault certificate create --vault-name "$FASTFOOD_SIGNING_VAULT" \
     --name fastfood-container-signing --policy @pipelines/signing/certificate-policy.json
   az keyvault certificate show --vault-name "$FASTFOOD_SIGNING_VAULT" \
     --name fastfood-container-signing --query kid -o tsv
   az keyvault certificate download --vault-name "$FASTFOOD_SIGNING_VAULT" \
     --name fastfood-container-signing --encoding PEM \
     --file pipelines/signing/fastfood-signing.pem
   openssl x509 -in pipelines/signing/fastfood-signing.pem -noout -subject -dates -fingerprint -sha256
   ```

   Review the subject and public fingerprint out of band. Commit only the **public** certificate through normal review. Set the protected non-secret pipeline variable `fastfoodSigningKeyId` to the reviewed **versioned** `https://<vault>.vault.azure.net/keys/<name>/<32-hex-version>` value. Never download the certificate secret/PFX or create a private-key pipeline variable. `certificate-policy.json` sets `exportable:false` and `reuseKey:false`.
3. Substitute the subscription and resource group in `signing-role.json`, review it, create that role, and assign it to the WIF principal at the dedicated vault (or narrower supported key/certificate scopes):

   ```sh
   # Use a reviewed temporary copy with your AssignableScopes, not the placeholders.
   az role definition create --role-definition /tmp/fastfood-signing-role.reviewed.json
   az role assignment create --assignee-object-id "$FASTFOOD_SIGNER_OBJECT_ID" \
     --assignee-principal-type ServicePrincipal --role 'FastFood Container Signer' \
     --scope "$FASTFOOD_SIGNING_VAULT_RESOURCE_ID"
   ```

   The custom data actions are public certificate/key read and remote sign. Provisioning belongs to a separate operator. AzureCLI@3 uses `allowNoSubscriptions:true`, so the signer does not need subscription-wide ARM visibility. Use an Azure DevOps project/agent that supports task v3.
4. Configure the repository-scoped publisher/reader connections and protected resources described in [pipelines.md](pipelines.md). Review the eight exact ACR scopes in `pipelines/signing/trust.json` against your registry. Register a vault certificate contact owned by the FastFood maintainers. A contact is vault-wide; review the effect before changing an existing vault's contacts.

   ```sh
   az keyvault certificate contact add --vault-name "$FASTFOOD_SIGNING_VAULT" \
     --email "$FASTFOOD_CERTIFICATE_OWNER_EMAIL"
   ```

   See the [certificate contact CLI](https://learn.microsoft.com/en-us/cli/azure/keyvault/certificate/contact) for the vault-wide notification configuration.
5. Run one trusted service CI (Order is a simple first demonstration), with `imageSigning: required`, and inspect `release-evidence`: a passing scan, attestation subjects, strict verification receipt, and `state: approved`. Then run that service CD with `signatureVerification: required`. No rebuild occurs in CD. Repeat for the other services before treating all Azure paths as operationally verified.

The signer installs Notation **1.3.2** and Azure Key Vault plugin **1.2.1**, validating pinned SHA-256 distribution checksums. It creates temporary `NOTATION_CONFIG` and `NOTATION_LIBEXEC` directories and imports a strict `ca` trust store, explicit full X.509 subject, and exact reviewed repository scopes. The plugin uses `credential_type=azurecli` under AzureCLI's federated session and `self_signed=true` for the checked-in self-signed certificate policy. Sign and verify failures propagate. Verification needs registry read access and public trust only; no Key Vault credential.

The self-signed certificate is a deliberately scoped demonstration trust anchor. For an enterprise CA, review the CA chain, switch the plugin configuration appropriately, deploy the reviewed public roots/intermediates, and test strict verification before switching the active key.

## Finance's existing third-party waiter

Finance's chart also deploys the pinned `ghcr.io/4tecture/k8s-init-wait-for` init image. Required mode includes it in the subject set; the external-image allowlist is **not** a signature exemption. Until the helper has a verifiable publisher signature and explicit reviewed trust, required Finance CD fails closed.

To use FastFood-owned trust without changing migration behavior, mirror the **exact index and referrers** into a dedicated ACR repository using `oras copy --recursive <source>@<digest> <destination>:<reviewed-tag>`, verify that the destination digest is unchanged, scan it, and sign that exact destination digest. Add the exact mirror subject to `external-images.json` and its repository to `trust.json`; override only `migration.waitForJob.image.repository` in the Finance deployment values. Keep its existing digest and migration lifecycle. Perform this once as a reviewed bootstrap action, retain the scan/signature evidence, and rerun required verification. This remote copy/signing operation requires explicit authorization and is not performed by the local fixtures.

## Isolated local signature fixture

```sh
bash tests/delivery/notation-fixture.sh
```

The fixture starts a unique loopback registry, creates disposable test keys in a temporary Notation configuration, trusts both test certificates but expects only the designated identity, and checks unsigned rejection, wrong-identity rejection, and trusted verification. Its explicit HTTP flags are limited to `127.0.0.1:<ephemeral-port>`. Fixture certificates/keys are removed and are never used in the production policy.

## Expiry and rotation

The policy uses a 12-month certificate and a 60-day expiry notification. At notification, inventory supported deployment and rollback digests, verify their current signatures, create a replacement non-exportable key/certificate, review the public fingerprint, and roll out overlapping public trust before changing the versioned key variable. Re-sign supported, previously verified digests and exercise required-mode deployment/rollback during the overlap. Retain evidence and the old public certificate as long as supported signatures need it.

No timestamp authority is configured. Strict verification of older signatures can fail after certificate expiry, so renewal alone is insufficient. Re-sign supported digests before expiry. A compromised signer requires explicit trust revocation and affected-release investigation; do not disable verification to recover. A reviewed RFC 3161 timestamp service can be added separately if long-term signature validation is needed.
