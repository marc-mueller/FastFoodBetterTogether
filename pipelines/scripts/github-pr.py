#!/usr/bin/env python3
"""GitHub PR feedback and Azure Boards validation for Azure Pipelines.

Inputs come from environment variables, never interpolated into shell source.
Only the GitHub repository API and the configured Azure DevOps collection are used.
"""
import argparse
import html
import json
import os
import re
import sys
from urllib.error import HTTPError
from urllib.parse import quote, urlparse
from urllib.request import Request, urlopen


def required(name):
    value = os.environ.get(name, '')
    if not value or value.startswith('$('):
        raise ValueError(f'Missing {name}')
    return value


def request_json(url, token, data=None, method=None):
    request = Request(url, data=None if data is None else json.dumps(data).encode(),
                      method=method, headers={'Authorization': f'Bearer {token}',
                      'Accept': 'application/json', 'Content-Type': 'application/json',
                      'User-Agent': 'FastFoodBetterTogether'})
    with urlopen(request, timeout=30) as response:
        return json.load(response)


class GitHub:
    def __init__(self):
        self.repository = required('BUILD_REPOSITORY_NAME')
        if not re.fullmatch(r'[\w.-]+/[\w.-]+', self.repository):
            raise ValueError('Expected GitHub owner/repository')
        self.token = required('GITHUB_TOKEN')
        self.base = f'https://api.github.com/repos/{self.repository}'
        self.number = required('FASTFOOD_PR_NUMBER')
        if not re.fullmatch(r'[1-9][0-9]*', self.number):
            raise ValueError('Invalid pull request number')

    def api(self, path, data=None):
        return request_json(self.base + path, self.token, data)

    def pull(self):
        return self.api(f'/pulls/{self.number}')

    def tested_head(self, pull):
        """Never attach an old CI/CD run's result to a newly pushed PR head."""
        commit = required('FASTFOOD_COMMIT')
        if not re.fullmatch(r'[0-9a-fA-F]{40}', commit):
            raise ValueError('Invalid tested commit SHA')
        if commit == pull['head']['sha']:
            return commit
        parents = self.api(f'/git/commits/{commit}')['parents']
        if len(parents) == 2 and parents[1]['sha'] == pull['head']['sha']:
            return parents[1]['sha']
        print('Skipping feedback: this run does not test the current PR head.')
        return None


def github_state(state):
    return {'succeeded': 'success', 'success': 'success',
            'pending': 'pending', 'queued': 'pending', 'inprogress': 'pending',
            'in_progress': 'pending', 'error': 'error'}.get(state.lower(), 'failure')


def set_status(client, state=None, description=None):
    pull = client.pull()
    sha = client.tested_head(pull)
    if sha is None:
        return
    target = os.environ.get('FASTFOOD_TARGET_URL', '')
    if not target:
        target = (required('SYSTEM_TEAMFOUNDATIONCOLLECTIONURI').rstrip('/') + '/' +
                  quote(required('SYSTEM_TEAMPROJECT'), safe='') +
                  '/_build/results?buildId=' + required('BUILD_BUILDID'))
    client.api(f'/statuses/{sha}', {
        'state': github_state(state or required('FASTFOOD_STATUS')),
        'context': required('FASTFOOD_CONTEXT'),
        'description': (description or required('FASTFOOD_DESCRIPTION'))[:140],
        'target_url': target})


def add_comment(client):
    marker = '<!-- ' + required('FASTFOOD_COMMENT_MARKER') + ' -->'
    if os.environ.get('FASTFOOD_SKIP_EXISTING', '').lower() == 'true':
        page = 1
        while True:
            comments = client.api(f'/issues/{client.number}/comments?per_page=100&page={page}')
            if any(marker in (item.get('body') or '') for item in comments):
                print('PR environment comment already exists.')
                return
            if len(comments) < 100:
                break
            page += 1
    client.api(f'/issues/{client.number}/comments',
               {'body': required('FASTFOOD_COMMENT') + '\n\n' + marker})


def work_item_ids(body):
    # Azure Boards links work items from the PR description via AB# mentions.
    return sorted({int(value) for value in re.findall(r'\bAB#([1-9][0-9]*)\b', body or '')})


def has_description(value):
    return bool(html.unescape(re.sub(r'<[^>]*>', '', value or '')).strip())


def check_work_items(client):
    pull = client.pull()
    if os.environ.get('FASTFOOD_METADATA_ONLY', '').lower() == 'true':
        os.environ['FASTFOOD_COMMIT'] = pull['head']['sha']
    ids = work_item_ids(pull.get('body'))
    problem = None
    if not ids:
        problem = 'Add an AB#<work-item-id> reference to the PR description'
    collection = required('SYSTEM_TEAMFOUNDATIONCOLLECTIONURI').rstrip('/')
    parsed = urlparse(collection)
    if parsed.scheme != 'https' or not (parsed.hostname == 'dev.azure.com' or
                                       (parsed.hostname or '').endswith('.visualstudio.com')):
        raise ValueError('Invalid Azure DevOps collection URL')
    project = quote(required('SYSTEM_TEAMPROJECT'), safe='')
    token = required('SYSTEM_ACCESSTOKEN')
    for item_id in ids:
        item = request_json(f'{collection}/{project}/_apis/wit/workitems/{item_id}?api-version=7.1', token)
        if not has_description(item.get('fields', {}).get('System.Description')):
            problem = f'Azure Boards work item {item_id} needs a description'
            break
    set_status(client, 'failure' if problem else 'success',
               problem or 'Linked Azure Boards work items have descriptions')
    if problem:
        raise ValueError(problem)


def validate_cleanup(client):
    pull = client.pull()
    if pull.get('state') != 'closed':
        raise ValueError('Refusing cleanup: GitHub PR is still open')
    if pull['base']['repo']['full_name'].lower() != client.repository.lower():
        raise ValueError('Refusing cleanup for a different repository')
    print(f'##vso[task.setvariable variable=validatedPullRequestId]{client.number}')
    print('##vso[task.setvariable variable=prIdValidated]true')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['status', 'comment', 'work-items', 'validate-cleanup'])
    args = parser.parse_args()
    client = GitHub()
    try:
        {'status': set_status, 'comment': add_comment, 'work-items': check_work_items,
         'validate-cleanup': validate_cleanup}[args.action](client)
    except Exception:
        if args.action == 'work-items':
            # API failures must not leave an earlier successful check green.
            set_status(client, 'failure', 'Azure Boards validation failed; see the Azure Pipelines run')
        raise


if __name__ == '__main__':
    try:
        main()
    except (ValueError, HTTPError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
