"""Operator helpers. Tokens stay in memory; Azure CLI defaults are never changed."""
import json
import subprocess
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CONFIG = json.loads((Path(__file__).parent / 'aksdemo.json').read_text())

def az(*args):
    process = subprocess.run(['az', *args, '--subscription', CONFIG['subscription'], '-o', 'json', '--only-show-errors'], capture_output=True, text=True)
    if process.returncode:
        # Never include stdout: some Azure commands return credential material.
        raise RuntimeError('Azure command failed: ' + ' '.join(args[:3]) + '\n' + process.stderr)
    return json.loads(process.stdout) if process.stdout.strip() else None

class DevOps:
    def __init__(self):
        self.token = az('account', 'get-access-token', '--resource', '499b84ac-1321-427f-aa17-267ca6975798')['accessToken']

    def request(self, path, method='GET', body=None, organization=False):
        base = CONFIG['organization'] + ('/' if organization else '/' + CONFIG['project'] + '/')
        req = urllib.request.Request(base + path, method=method,
            headers={'Authorization': 'Bearer ' + self.token, 'Content-Type': 'application/json', 'Accept': 'application/json', 'X-TFS-FedAuthRedirect': 'Suppress'},
            data=json.dumps(body).encode() if body is not None else None)
        try:
            with urllib.request.urlopen(req, timeout=60) as response:
                data = response.read()
                return json.loads(data) if data else None
        except urllib.error.HTTPError as error:
            # Response messages are useful, but a service endpoint response could
            # echo submitted credentials. Deliberately report only status/path.
            raise RuntimeError(f'DevOps {method} {path}: HTTP {error.code}') from None

def save_public(path, value):
    Path(path).write_text(json.dumps(value, indent=2) + '\n')
