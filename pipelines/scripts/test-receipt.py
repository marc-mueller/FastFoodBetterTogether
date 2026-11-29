#!/usr/bin/env python3
import hashlib,json,pathlib,sys
root=pathlib.Path(sys.argv[1]); run=sys.argv[2]
files={str(p.relative_to(root)):hashlib.sha256(p.read_bytes()).hexdigest() for p in root.rglob('*') if p.is_file()}
assert files and any(p.endswith('status.json') for p in files), 'Missing exported evidence'
for path in root.rglob('status.json'):
    status=json.loads(path.read_text())
    assert status['run']==run and status['exitCode']==0, 'Failed/stale evidence'
receipt=root.parent/'test-evidence.json'
data=json.loads(receipt.read_text()) if receipt.exists() else {}
data[root.name]={'run':run,'files':files,'gate':'Evidence.dll verify + final-image test-gate'}
receipt.write_text(json.dumps(data,indent=2)+'\n')
