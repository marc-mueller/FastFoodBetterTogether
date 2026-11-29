import copy
import importlib.util
import json
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'pipelines/scripts'))
spec = importlib.util.spec_from_file_location('pr_demo', ROOT/'pipelines/scripts/pr-signing-demo.py')
demo = importlib.util.module_from_spec(spec); spec.loader.exec_module(demo)

class PrSigningDemoTests(unittest.TestCase):
    def setUp(self):
        self.build = {'id': 123, 'definition': {'id': 171, 'name': 'ci-orderservice'},
            'repository': {'id': 'example-repository'}, 'status': 'completed', 'result': 'succeeded',
            'reason': 'pullRequest', 'sourceBranch': 'refs/pull/99/merge', 'sourceVersion': 'a'*40}

    def validate(self):
        return demo.validate_build(self.build, 'orderservice', '123', 'example-repository')

    def test_successful_pr_candidate(self):
        self.assertEqual(self.validate()['commit'], 'a'*40)

    def test_failed_or_incomplete_candidate_rejected(self):
        for key, value in [('result', 'failed'), ('result', 'partiallySucceeded'), ('status', 'inProgress')]:
            with self.subTest(key=key,value=value):
                original=self.build[key]; self.build[key]=value
                with self.assertRaises(ValueError): self.validate()
                self.build[key]=original

    def test_wrong_pipeline_repository_run_or_branch_rejected(self):
        for change in [ {'definition': {'id': 163,'name':'ci-financeservice'}}, {'repository': {'id':'other'}},
                        {'id':124}, {'sourceBranch':'refs/heads/main'}, {'reason':'manual'}, {'sourceVersion':'mutable-tag'} ]:
            with self.subTest(change=change):
                original=copy.deepcopy(self.build);self.build.update(change)
                with self.assertRaises(ValueError):self.validate()
                self.build=original

    def test_pr_trust_cannot_authorize_release_repositories(self):
        regular=json.loads((ROOT/'pipelines/signing/trust.json').read_text())
        pr=json.loads((ROOT/'pipelines/signing/pr-demo-trust.json').read_text())
        self.assertNotEqual(regular['identity'],pr['identity'])
        self.assertFalse(set(regular['registryScopes']) & set(pr['registryScopes']))
        self.assertEqual(len(pr['registryScopes']),8)
        self.assertTrue(all(s.startswith('4taksdemoacr.azurecr.io/pr/') and '*' not in s for s in pr['registryScopes']))

    def test_demo_has_no_pr_checkout_or_automatic_trigger(self):
        import yaml
        pipeline=yaml.safe_load((ROOT/'pipelines/demo-sign-pr.yml').read_text())
        self.assertEqual(pipeline['trigger'],'none');self.assertEqual(pipeline['pr'],'none')
        steps=pipeline['stages'][0]['jobs'][0]['steps']
        self.assertEqual([s['checkout'] for s in steps if 'checkout' in s],['self'])
        self.assertEqual(pipeline['pool']['vmImage'],'ubuntu-24.04')

if __name__=='__main__':unittest.main()
