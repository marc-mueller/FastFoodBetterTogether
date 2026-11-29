import hashlib
from pathlib import Path
import subprocess
import unittest
import yaml

ROOT=Path(__file__).resolve().parents[2]
FINANCE=ROOT/'src/services/finance/FinanceService/chart/financeservice'
DAPR=ROOT/'src/chart/daprenv'

class ChartTests(unittest.TestCase):
    def render(self,chart,settings,ok=True):
        if 'financeservice' in str(chart): settings={'database.useInMemoryDatabase':False,'migration.enabled':True,**settings}
        cmd=['helm','template','fixture',str(chart)]
        for key,value in settings.items(): cmd+=['--set-string' if isinstance(value,str) else '--set',f'{key}={str(value).lower() if isinstance(value,bool) else value}']
        result=subprocess.run(cmd,capture_output=True,text=True)
        self.assertEqual(result.returncode==0,ok,result.stderr)
        return list(yaml.safe_load_all(result.stdout)) if ok else []
    def test_finance_existing_secret(self):
        for chart in (FINANCE,ROOT/'src/chart/fastfood/charts/financeservice-0.2.1.tgz'):
            docs=self.render(chart,{'database.existingSecret':'external-db','database.existingSecretKey':'sql'})
            self.assertFalse(any(d and d.get('kind')=='Secret' for d in docs))
            refs=str(docs);self.assertIn("'name': 'external-db'",refs);self.assertIn("'key': 'sql'",refs)
    def test_finance_demo_secret(self):
        docs=self.render(FINANCE,{'database.createSecret':True,'database.connectionString':'Server=demo'})
        secret=next(d for d in docs if d and d.get('kind')=='Secret')
        self.assertEqual(secret['stringData']['ConnectionStrings__FinanceDatabase'],'Server=demo')
        for kind in ('Deployment','Job'):
            workload=next(d for d in docs if d and d.get('kind')==kind)
            self.assertIn("'name': 'financeservice-database'",str(workload))
            self.assertNotIn('Server=demo',str(workload))
    def test_finance_workload_identity_connection(self):
        docs=self.render(FINANCE,{'database.connectionString':'Server=demo;Encrypt=True;'})
        self.assertFalse(any(d and d.get('kind')=='Secret' for d in docs))
    def test_finance_conflicts_and_incomplete(self):
        for config in ({'database.existingSecret':'external','database.createSecret':True}, {'database.existingSecret':'external','database.connectionString':'secret'}, {'database.createSecret':True}, {'database.existingSecret':'external','database.existingSecretKey':''}): self.render(FINANCE,config,False)
    def test_redis_existing_and_demo(self):
        for chart in (DAPR,ROOT/'src/chart/fastfood/charts/daprenv-0.1.0.tgz'):
            docs=self.render(chart,{'dapr.existingRedisSecret':'external-redis','dapr.existingRedisSecretKey':'password'})
            self.assertFalse(any(d and d.get('kind')=='Secret' for d in docs))
            self.assertIn("'key': 'password'",str(docs))
            docs=self.render(chart,{'dapr.redisPassword':'demo'})
            self.assertTrue(any(d and d.get('kind')=='Secret' for d in docs))
            self.render(chart,{'dapr.createRedisSecret':False},False)
            self.render(chart,{'dapr.existingRedisSecret':'external','dapr.redisPassword':'conflict'},False)
    def test_reproducible_packages(self):
        paths=list((ROOT/'src').rglob('*.tgz'))
        before={p:hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}
        subprocess.run(['python3',str(ROOT/'pipelines/scripts/package-charts.py')],check=True)
        self.assertEqual(before,{p:hashlib.sha256(p.read_bytes()).hexdigest() for p in paths})

if __name__=='__main__': unittest.main()
