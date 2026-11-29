import os
from pathlib import Path
import subprocess
import tempfile
import unittest
ROOT=Path(__file__).resolve().parents[2]
class CacheTests(unittest.TestCase):
    def test_denied_cache_retries_without_cache(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp); log=root/'calls'; docker=root/'docker'
            docker.write_text('''#!/bin/sh
printf '%s\\n' "$*" >> "$CALLS"
case "$*" in *--cache-from*) echo 'registry cache permission denied' >&2; exit 1;; esac
exit "${FINAL_EXIT:-0}"
''');docker.chmod(0o755)
            env={**os.environ,'PATH':temp+os.pathsep+os.environ['PATH'],'CALLS':str(log),'FASTFOOD_CACHE_MODE':'write','FASTFOOD_CACHE_REF':'registry.test/cache:image-linux-amd64'}
            command=['bash',str(ROOT/'pipelines/scripts/buildx.sh'),'--target','final','.']
            result=subprocess.run(command,env=env,capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr)
            calls=log.read_text().splitlines();self.assertEqual(len(calls),2)
            self.assertIn('--cache-to',calls[0]);self.assertNotIn('--cache-',calls[1]);self.assertIn('--target final',calls[1])
            env['FINAL_EXIT']='7'
            result=subprocess.run(command,env=env,capture_output=True,text=True)
            self.assertEqual(result.returncode,7,'Uncached build/test failures must propagate')

if __name__=='__main__':unittest.main()
