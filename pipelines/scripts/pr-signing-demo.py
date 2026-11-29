#!/usr/bin/env python3
"""Treat PR artifacts as data; execute only this trusted-branch verifier."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import urllib.parse
import urllib.request
from types import SimpleNamespace
import release

SERVICES = {'financeservice': 163, 'frontendcustomerorderstatus': 167, 'frontendkitchenmonitor': 168,
            'frontendselfservicepos': 169, 'kitchenservice': 170, 'orderservice': 171}
ROOT = Path(__file__).resolve().parents[2]

def validate_build(build, service, run_id, repository_id):
    release.require(service in SERVICES and str(build['id']) == run_id, 'Wrong candidate run/service')
    release.require(build['definition']['id'] == SERVICES[service] and build['definition']['name'] == 'ci-' + service, 'Unexpected producer pipeline')
    release.require(build['repository']['id'].lower() == repository_id.lower(), 'Wrong source repository')
    release.require(build['status'] == 'completed' and build['result'] == 'succeeded', 'Candidate CI must have succeeded')
    release.require(build['reason'] == 'pullRequest' and re.fullmatch(r'refs/pull/[1-9][0-9]*/merge', build['sourceBranch']), 'Only PR validation runs are eligible')
    release.require(re.fullmatch(r'[a-f0-9]{40}', build['sourceVersion']), 'Invalid immutable source commit')
    return {'service': service, 'run': run_id, 'pipeline': str(SERVICES[service]), 'commit': build['sourceVersion'], 'branch': build['sourceBranch']}

def prepare(args):
    release.require(re.fullmatch(r'[1-9][0-9]*', args.run), 'A numeric candidate CI run ID is required')
    release.require(os.environ.get('BUILD_SOURCEBRANCH') == 'refs/heads/main', 'Signing demonstration code must run from main')
    # Use only the pipeline's configured collection/project, never an artifact URL.
    base = os.environ['SYSTEM_COLLECTIONURI'].rstrip('/') + '/' + urllib.parse.quote(os.environ['SYSTEM_TEAMPROJECTID'])
    url = base + '/_apis/build/builds/' + args.run + '?api-version=7.1'
    req = urllib.request.Request(url, headers={'Authorization': 'Bearer ' + os.environ['SYSTEM_ACCESSTOKEN'], 'Accept': 'application/json'})
    with urllib.request.urlopen(req, timeout=30) as response: build = json.load(response)
    producer = validate_build(build, args.service, args.run, os.environ['BUILD_REPOSITORY_ID'])
    release.write(args.producer, producer)
    print('Selected successful PR producer:', json.dumps(producer))
    print('##vso[task.setvariable variable=candidatePipelineId]' + producer['pipeline'])

def verify(args):
    producer = release.read(args.producer)
    names = [producer['service']]
    if producer['service'] == 'orderservice': names.append('orderservice-actors')
    if producer['service'] == 'financeservice': names.append('financeservice-dbdeployment')
    root = Path(args.artifacts)
    catalog = release.read(ROOT/'src/build/images.json')
    exceptions = ROOT/'pipelines/security/scan-exceptions.json'
    for name in names:
        directory = root/'release-evidence'/name
        manifest = release.validate_manifest(release.read(directory/'release.json'), producer['run'], producer['pipeline'], producer['commit'], False)
        release.require(manifest['repository'] == '4taksdemoacr.azurecr.io/pr/' + name, 'PR signer cannot sign a trusted release repository')
        release.verify_release_files(directory, manifest)
        expected = {suite['id'] for suite in catalog[name]['suites']}
        if expected:
            receipts = manifest['testEvidence']
            release.require(len(receipts) == 1, 'Expected one complete suite collection per image')
            artifact, receipt = next(iter(receipts.items()))
            release.require(re.fullmatch(re.escape(producer['run']) + r'-[1-9][0-9]*', receipt['run']), 'Evidence belongs to another run')
            subprocess.run(['dotnet', str(ROOT/'src/build/Evidence/bin/Release/net11.0/Evidence.dll'), 'verify',
                str(ROOT/'src/build/images.json'), name, str(root/(artifact+'-raw')), receipt['run']], check=True)
        else:
            release.require(name == 'financeservice-dbdeployment', 'Unexpected untested image')
        # Re-fetch registry evidence and rescan with trusted tooling. Never execute
        # a script, binary, chart hook or container from the downloaded artifacts.
        manifest['attestations'], manifest['platforms'] = release.attestations(manifest['subject'], directory)
        manifest.pop('signature', None)
        manifest['state'] = 'candidate'
        release.write(directory/'release.json', manifest)
        release.scan(SimpleNamespace(release=str(directory/'release.json'), exceptions=str(exceptions)))
        (directory/'subjects.txt').write_text(manifest['subject']+'\n')
    (root/'signing-images.txt').write_text('\n'.join(names)+'\n')

if __name__ == '__main__':
    parser = argparse.ArgumentParser(); sub = parser.add_subparsers(dest='command', required=True)
    p=sub.add_parser('prepare');p.add_argument('--service',choices=SERVICES,required=True);p.add_argument('--run',required=True);p.add_argument('--producer',required=True)
    p=sub.add_parser('verify');p.add_argument('--artifacts',required=True);p.add_argument('--producer',required=True)
    args=parser.parse_args();globals()[args.command](args)
