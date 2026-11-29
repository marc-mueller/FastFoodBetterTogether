import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[2]
class ContextTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name);self.log=self.root/'calls'
        mock='''#!/usr/bin/env python3
import os,sys,pathlib
name=pathlib.Path(sys.argv[0]).name;args=sys.argv[1:]
with open(os.environ['CALLS'],'a') as f:f.write(name+' '+ ' '.join(args)+'\\n')
if name=='kind':
 if args==['get','clusters']:print('fastfood-training')
 if args[:2]==['get','kubeconfig']:print('fixture')
if name=='kubectl' and 'config' in args:
 query=' '.join(args)
 if 'context.cluster' in query:print(os.environ.get('MAPPED_CLUSTER','kind-fastfood-training'))
 elif 'cluster.server' in query:print('https://127.0.0.1:6550')
 elif 'current-context' in query:print('production-context')
if name=='helm' and args==['version','--short']:print('v4.3.1')
'''
        for name in ('kubectl','kind','docker','helm'):
            p=self.root/name;p.write_text(mock);p.chmod(0o755)
        self.env={**os.environ,'PATH':str(self.root)+os.pathsep+os.environ['PATH'],'CALLS':str(self.log)}
    def test_existing_cluster_ignores_other_current_context(self):
        result=subprocess.run(['bash',str(ROOT/'demos/Kubernetes/setup.sh')],env=self.env,capture_output=True,text=True)
        self.assertEqual(result.returncode,0,result.stderr)
        calls=self.log.read_text().splitlines()
        self.assertNotIn('kind create cluster', '\n'.join(calls))
        for call in calls:
            if call.startswith('kubectl '):self.assertIn('--context kind-fastfood-training',call)
            if call.startswith('helm ') and ('upgrade' in call or ' test ' in call):self.assertIn('--kube-context kind-fastfood-training',call)
        self.assertTrue(any('kind load docker-image' in c and '--name fastfood-training' in c for c in calls))
        self.assertFalse(any('use-context' in c for c in calls))
    def test_incompatible_context_fails_before_mutation(self):
        env={**self.env,'MAPPED_CLUSTER':'production'}
        result=subprocess.run(['bash',str(ROOT/'demos/Kubernetes/setup.sh'),'--context','production-context'],env=env,capture_output=True,text=True)
        self.assertNotEqual(result.returncode,0)
        calls=self.log.read_text()
        self.assertNotIn('docker ',calls);self.assertNotIn('kind create',calls);self.assertNotIn('helm ',calls)

if __name__=='__main__':unittest.main()
