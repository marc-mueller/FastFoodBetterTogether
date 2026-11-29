#!/usr/bin/env python3
"""Provision the explicitly configured demo vault; never export a private key."""
import argparse
import base64
import json
import ipaddress
import time
import uuid
from pathlib import Path
from azure import CONFIG as c, ROOT, az, save_public

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--apply', action='store_true', required=True)
    parser.add_argument('--operator-ip', help='Reviewed operator public IPv4 for a deny-by-default vault')
    options = parser.parse_args()
    operator_ip = str(ipaddress.IPv4Address(options.operator_ip)) if options.operator_ip else None
    firewall = c.get('firewallDefault', 'Deny')
    assert firewall in ('Allow', 'Deny') and (firewall == 'Allow' or operator_ip), 'A deny-by-default setup needs an explicit operator IPv4'
    tags = ['application=FastFood', 'purpose=container-signing', 'owner=FastFood-demo-maintainers']
    vaults = az('keyvault', 'list', '--resource-group', c['resourceGroup'])
    existing = next((v for v in vaults if v['name'] == c['vault']), None)
    if existing:
        vault = az('keyvault', 'show', '--name', c['vault'])
        assert vault.get('tags', {}).get('purpose') == 'container-signing', 'Existing vault is not owned by this setup'
    else:
        vault = az('keyvault', 'create', '--name', c['vault'], '--resource-group', c['resourceGroup'],
                   '--location', c['location'], '--sku', 'standard', '--enable-rbac-authorization', 'true',
                   '--enable-purge-protection', 'true', '--retention-days', '90', '--default-action', firewall,
                   '--bypass', 'None', '--tags', *tags)
    assert vault['properties']['enableRbacAuthorization'] and vault['properties']['enablePurgeProtection']
    assert vault['properties']['sku']['name'].lower() == 'standard'
    assert vault['properties']['networkAcls']['defaultAction'] == firewall, 'Review vault firewall changes before provisioning'
    if firewall == 'Deny':
        az('keyvault', 'network-rule', 'add', '--name', c['vault'], '--resource-group', c['resourceGroup'], '--ip-address', operator_ip + '/32')
    print('Configured Standard vault:', vault['name'], flush=True)
    resource_id = vault['id']
    role = json.loads((ROOT/'pipelines/signing/signing-role.json').read_text())
    role['AssignableScopes'] = [f"/subscriptions/{c['subscription']}/resourceGroups/{c['resourceGroup']}"]
    roles = az('role', 'definition', 'list', '--name', role['Name'])
    if roles:
        assert roles[0]['permissions'][0]['dataActions'] == role['DataActions'], 'Review existing custom role mismatch'
        assert len(roles[0]['permissions']) == 1 and not roles[0]['permissions'][0]['actions'] and not roles[0]['permissions'][0]['notDataActions'], 'Unexpected role permissions'
        role_id = roles[0]['name']
    else:
        role_id = az('role', 'definition', 'create', '--role-definition', json.dumps(role))['name']
    # Grant the operator temporary certificate-management access, not secret export.
    token = az('account', 'get-access-token')['accessToken']
    claims = json.loads(base64.urlsafe_b64decode(token.split('.')[1] + '==='))
    operator = claims['oid']
    temporary_assignment = str(uuid.uuid4())
    az('role', 'assignment', 'create', '--name', temporary_assignment, '--assignee-object-id', operator,
       '--assignee-principal-type', 'User', '--role', 'Key Vault Certificates Officer', '--scope', resource_id)
    state_path = Path(__file__).parent/'aksdemo-state.json'
    previous = json.loads(state_path.read_text()) if state_path.exists() else {}
    state = {**previous, 'vault': resource_id, 'sku': 'Standard', 'publicNetworkAccess': 'Enabled', 'firewallDefault': firewall, 'signers': []}
    if operator_ip: state['operatorIpv4'] = operator_ip + '/32'
    try:
        for signer in c['signers']:
            identities = az('identity', 'list', '--resource-group', c['resourceGroup'])
            identity = next((i for i in identities if i['name'] == signer['name']), None)
            if identity:
                assert identity.get('tags', {}).get('purpose') == 'container-signing', 'Existing identity not owned by setup'
            else:
                identity = az('identity', 'create', '--name', signer['name'], '--resource-group', c['resourceGroup'],
                              '--location', c['location'], '--tags', *tags)
            for attempt in range(24):
                try:
                    certificates = az('keyvault', 'certificate', 'list', '--vault-name', c['vault'])
                    break
                except RuntimeError as error:
                    if 'Forbidden' not in str(error) or attempt == 23: raise
                    time.sleep(5)
            if any(x['id'].rstrip('/').endswith('/' + signer['name']) for x in certificates):
                cert = az('keyvault', 'certificate', 'show', '--vault-name', c['vault'], '--name', signer['name'])
            else:
                az('keyvault', 'certificate', 'create', '--vault-name', c['vault'], '--name', signer['name'],
                          '--policy', '@' + str(ROOT/'pipelines/signing'/signer['policy']))
                for attempt in range(24):
                    try:
                        cert = az('keyvault', 'certificate', 'show', '--vault-name', c['vault'], '--name', signer['name'])
                        if cert.get('kid') and cert.get('policy'): break
                    except RuntimeError as error:
                        if 'CertificateNotFound' not in str(error): raise
                    time.sleep(5)
            assert cert['policy']['keyProperties']['exportable'] is False
            assert cert['policy']['keyProperties']['keyType'] == 'RSA'
            assert cert['policy']['x509CertificateProperties']['subject'] == json.loads((ROOT/'pipelines/signing'/signer['policy']).read_text())['x509CertificateProperties']['subject']
            # Only the public X.509 DER bytes are returned by the certificate API.
            public = base64.b64encode(base64.b64decode(cert['cer'])).decode()
            pem = '-----BEGIN CERTIFICATE-----\n' + '\n'.join(public[i:i+64] for i in range(0,len(public),64)) + '\n-----END CERTIFICATE-----\n'
            (ROOT/'pipelines/signing'/signer['certificate']).write_text(pem)
            for collection in ('keys', 'certificates'):
                scope = resource_id + '/' + collection + '/' + signer['name']
                assignments = az('role', 'assignment', 'list', '--scope', scope)
                if not any(x['principalId'] == identity['principalId'] and x['roleDefinitionId'].endswith('/'+role_id) for x in assignments):
                    az('role', 'assignment', 'create', '--assignee-object-id', identity['principalId'],
                       '--assignee-principal-type', 'ServicePrincipal', '--role', role_id, '--scope', scope)
            old_signer = next((s for s in previous.get('signers', []) if s['name'] == signer['name']), {})
            state['signers'].append({**old_signer, 'name': signer['name'], 'identity': identity['id'], 'clientId': identity['clientId'],
                'principalId': identity['principalId'], 'keyId': cert['kid'], 'certificateId': cert['id'],
                'expires': cert['attributes']['expires'], 'subject': cert['policy']['x509CertificateProperties']['subject']})
            print('Configured non-exportable signer:', signer['name'], flush=True)
        save_public(Path(__file__).parent/'aksdemo-state.json', state)
    finally:
        az('role', 'assignment', 'delete', '--ids', resource_id + '/providers/Microsoft.Authorization/roleAssignments/' + temporary_assignment)
    print('Removed task-created operator certificate role. Public configuration saved.')

if __name__ == '__main__': main()
