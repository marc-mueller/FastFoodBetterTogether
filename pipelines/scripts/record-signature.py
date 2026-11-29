#!/usr/bin/env python3
import json,pathlib,sys
root=pathlib.Path(sys.argv[1]); manifest=json.loads((root/'release.json').read_text()); receipt=json.loads((root/'signature.json').read_text())
assert manifest['state']=='scanned' and receipt['verifiedSubjects']==[manifest['subject']]
manifest['signature']={**receipt,'subject':manifest['subject']}; manifest['state']='approved'
(root/'release.json').write_text(json.dumps(manifest,indent=2)+'\n')
