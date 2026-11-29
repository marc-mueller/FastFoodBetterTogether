#!/usr/bin/env python3
"""Nightly re-scan: resolve a version tag once, then scan only its immutable digest."""
import argparse
import json
from pathlib import Path
from types import SimpleNamespace
import release

parser=argparse.ArgumentParser()
parser.add_argument('reference');parser.add_argument('output');parser.add_argument('exceptions')
args=parser.parse_args()
image_digest=release.digest(release.run('docker','buildx','imagetools','inspect',args.reference,'--format','{{.Manifest.Digest}}').strip())
repository=args.reference.split('@')[0]
head,tail=repository.rsplit('/',1)
repository=head+'/'+tail.split(':')[0]
subject=repository+'@'+image_digest
index=json.loads(release.run('docker','buildx','imagetools','inspect',subject,'--raw'))
platforms=[{'digest':m['digest'],'platform':m['platform']} for m in index.get('manifests',[]) if m.get('platform',{}).get('os') not in (None,'unknown')]
release.require(platforms, 'Nightly container scanning requires a platform-index image from the current BuildKit producer')
output=Path(args.output);output.mkdir(parents=True,exist_ok=True)
path=output/'scan-subject.json'
release.write(path,{'state':'candidate','subject':subject,'selectedReference':args.reference,'platforms':platforms})
release.scan(SimpleNamespace(release=path,exceptions=args.exceptions))
