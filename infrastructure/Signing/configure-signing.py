#!/usr/bin/env python3
"""Create only FastFood signing connections/checks; never queue a pipeline."""
import argparse
import json
from pathlib import Path
from azure import CONFIG as c, ROOT, DevOps, az, save_public

CI_NAMES = ['ci-financeservice', 'ci-orderservice', 'ci-kitchenservice', 'ci-frontendcustomerorderstatus', 'ci-frontendkitchenmonitor', 'ci-frontendselfservicepos']
BRANCH_TYPE = {'id': 'fe1de3ee-a436-41b4-bb20-f6eb4cb879a7', 'name': 'Task Check'}

def protect(api, endpoint, branches, approval=None):
    resource = {'type': 'endpoint', 'id': endpoint['id'], 'name': endpoint['name']}
    result = api.request('_apis/pipelines/checks/queryconfigurations?$expand=settings&api-version=7.1-preview.1', 'POST', [resource])
    existing = result.get('value', [])
    settings = {'displayName': 'FastFood trusted pipeline code only',
        'definitionRef': {'id': '86b05a0c-73e6-4f7d-b3cf-e38f3b39a75b', 'name': 'evaluatebranchProtection', 'version': '0.0.1'},
        'inputs': {'allowedBranches': branches, 'ensureProtectionOfBranch': 'true', 'allowUnknownStatusBranch': 'false'}}
    branch = next((x for x in existing if x.get('settings', {}).get('definitionRef', {}).get('id') == settings['definitionRef']['id']), None)
    if branch:
        assert branch['settings']['inputs'] == settings['inputs'] and not branch.get('isDisabled'), 'Review existing branch check mismatch'
    else:
        api.request('_apis/pipelines/checks/configurations?api-version=7.1-preview.1', 'POST',
                    {'resource': resource, 'type': BRANCH_TYPE, 'timeout': 60, 'settings': settings})
    existing_approval = next((x for x in existing if x['type']['name'] == 'Approval'), None)
    if approval and existing_approval:
        assert not existing_approval.get('isDisabled') and existing_approval['settings']['minRequiredApprovers'] >= 1, 'Approval check must be enabled'
        assert {x['id'] for x in existing_approval['settings']['approvers']} == {approval}, 'Review existing approver mismatch'
    elif approval:
        api.request('_apis/pipelines/checks/configurations?api-version=7.1-preview.1', 'POST',
            {'resource': resource, 'type': {'id': '8c6f20a7-a545-4486-9777-f762fafe0d4d', 'name': 'Approval'}, 'timeout': 1440,
             'settings': {'approvers': [{'id': approval}], 'executionOrder': 'anyOrder', 'minRequiredApprovers': 1,
                 'instructions': 'Review the exact successful PR run, commit and subjects. This authorizes only the separate FastFood PR demo signer; never approve code executing from a PR branch.', 'blockedApprovers': []}})

def authorize(api, endpoint, ids):
    path = '_apis/pipelines/pipelinepermissions/endpoint/' + endpoint['id'] + '?api-version=7.1-preview.1'
    old = api.request(path)
    desired = {int(i) for i in ids}
    entries = {int(p['id']): {'id': int(p['id']), 'authorized': int(p['id']) in desired} for p in old.get('pipelines', [])}
    entries.update({i: {'id': i, 'authorized': True} for i in desired})
    api.request(path, 'PATCH', {'allPipelines': {'authorized': False}, 'pipelines': list(entries.values())})

def main():
    parser = argparse.ArgumentParser(); parser.add_argument('--apply', action='store_true', required=True); parser.parse_args()
    state_path = Path(__file__).parent/'aksdemo-state.json'
    state = json.loads(state_path.read_text()); api = DevOps()
    user = api.request('_apis/connectionData?connectOptions=1', organization=True)['authenticatedUser']
    endpoints = api.request('_apis/serviceendpoint/endpoints?api-version=7.1')['value']
    definitions = api.request('_apis/build/definitions?api-version=7.1')['value']
    ids = {p['name']: p['id'] for p in definitions}
    repo = next(x for x in api.request('_apis/git/repositories?api-version=7.1')['value'] if x['name'] == 'FastFood')
    if 'demo-sign-pr' not in ids:
        demo = api.request('_apis/pipelines?api-version=7.1', 'POST', {'name': 'demo-sign-pr', 'folder': '\\Fastfood\\Demo',
            'configuration': {'type': 'yaml', 'path': '/pipelines/demo-sign-pr.yml', 'repository': {'id': repo['id'], 'type': 'azureReposGit', 'defaultBranch': 'refs/heads/main'}}})
        ids['demo-sign-pr'] = demo['id']
    for signer in state['signers']:
        endpoint = next((x for x in endpoints if x['name'] == signer['name']), None)
        if endpoint:
            assert endpoint['authorization']['scheme'] == 'WorkloadIdentityFederation'
            assert endpoint['authorization']['parameters']['serviceprincipalid'] == signer['clientId'], 'Identity mismatch'
        else:
            endpoint = api.request('_apis/serviceendpoint/endpoints?api-version=7.1', 'POST',
                {'name': signer['name'], 'type': 'azurerm', 'url': 'https://management.azure.com/', 'isShared': False, 'isReady': True,
                 'description': 'FastFood dedicated non-exportable signer. Key/certificate scopes only; no ARM deployment rights.',
                 'authorization': {'scheme': 'WorkloadIdentityFederation', 'parameters': {'tenantid': c['tenant'], 'serviceprincipalid': signer['clientId']}},
                 'data': {'subscriptionId': c['subscription'], 'subscriptionName': 'Microsoft Azure Sponsorship', 'environment': 'AzureCloud',
                          'scopeLevel': 'Subscription', 'creationMode': 'Manual', 'identityType': 'ManagedIdentity', 'resourceId': signer['identity']},
                 'serviceEndpointProjectReferences': [{'projectReference': {'id': c['projectId'], 'name': c['project']}, 'name': signer['name']}]})
        auth = endpoint['authorization']['parameters']
        issuer, subject = auth['workloadIdentityFederationIssuer'], auth['workloadIdentityFederationSubject']
        credentials = az('identity', 'federated-credential', 'list', '--identity-name', signer['name'], '--resource-group', c['resourceGroup'])
        credential = next((x for x in credentials if x['name'] == 'azure-devops'), None)
        if credential:
            assert credential['issuer'] == issuer and credential['subject'] == subject, 'Federation mismatch'
        else:
            az('identity', 'federated-credential', 'create', '--name', 'azure-devops', '--identity-name', signer['name'],
               '--resource-group', c['resourceGroup'], '--issuer', issuer, '--subject', subject, '--audiences', 'api://AzureADTokenExchange')
        is_demo = signer['name'] == 'fastfood-pr-demo-signing'
        protect(api, endpoint, 'refs/heads/main' if is_demo else 'refs/heads/main,refs/heads/release/*', user['id'] if is_demo else None)
        authorize(api, endpoint, [ids['demo-sign-pr']] if is_demo else [ids[n] for n in CI_NAMES])
        signer.update({'serviceConnectionId': endpoint['id'], 'federationIssuer': issuer, 'federationSubject': subject})
        print('Configured protected WIF connection:', signer['name'], flush=True)
    state['demoPipelineId'] = ids['demo-sign-pr']; state['approver'] = {'id': user['id'], 'name': user['providerDisplayName']}
    save_public(state_path, state)
    main_signer, demo_signer = state['signers']
    (ROOT/'pipelines/config/var-signing-aksdemo.yml').write_text('# Public versioned key identifiers; private keys never leave Key Vault.\nvariables:\n  - name: fastfoodSigningKeyId\n    value: ' + main_signer['keyId'] + '\n  - name: fastfoodPrDemoSigningKeyId\n    value: ' + demo_signer['keyId'] + '\n')
    print('Configured demo pipeline; no run queued. Publish reviewed repository changes before running it from main.')

if __name__ == '__main__': main()
