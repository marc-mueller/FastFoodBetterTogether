import datetime as dt
import importlib.util
import json
from pathlib import Path
import unittest
import tempfile
from types import SimpleNamespace
from unittest.mock import patch

ROOT=Path(__file__).resolve().parents[2]
spec=importlib.util.spec_from_file_location('release',ROOT/'pipelines/scripts/release.py')
release=importlib.util.module_from_spec(spec);spec.loader.exec_module(release)
SUBJECT='registry.test/service@sha256:'+'a'*64

class ReleaseTests(unittest.TestCase):
    def report(self):
        return {'SchemaVersion':2,'ArtifactName':SUBJECT,'ArtifactType':'container_image','Metadata':{'ImageID':'sha256:'+'d'*64},'Results':[{'Target':'rootfs','Class':'os-pkgs','Type':'ubuntu','Vulnerabilities':[]}]}
    def test_clean_digest_scan(self): release.scan_gate(self.report(),SUBJECT,[])
    def test_missing_scan(self):
        with self.assertRaises(ValueError): release.scan_gate({},SUBJECT,[])
    def test_wrong_digest_scan(self):
        with self.assertRaises(ValueError): release.scan_gate(self.report(),SUBJECT+'b',[])
    def test_empty_scan_results(self):
        report=self.report();report['Results']=[]
        with self.assertRaises(ValueError): release.scan_gate(report,SUBJECT,[])
    def test_unfixed_high_is_blocked(self):
        report=self.report();report['Results'][0]['Vulnerabilities']=[{'VulnerabilityID':'CVE-TEST','PkgName':'lib','Severity':'HIGH','FixedVersion':''}]
        with self.assertRaises(ValueError): release.scan_gate(report,SUBJECT,[])
        exception={'subject':SUBJECT,'id':'CVE-TEST','package':'lib','owner':'demo maintainer','reason':'Fixture','reviewed':'2026-11-01','expires':'2026-11-25'}
        release.scan_gate(report,SUBJECT,[exception],dt.date(2026,11,17))
        with self.assertRaises(ValueError): release.scan_gate(report,SUBJECT,[exception],dt.date(2026,11,26))
    def manifest(self):
        return {'schemaVersion':1,'state':'scanned','repository':'registry.test/service','digest':'sha256:'+'a'*64,'subject':SUBJECT,'producer':{'run':'11','pipeline':'22'},'sourceCommit':'f'*40,'scan':{'file':'scan.json'},'attestations':[{}],'testEvidence':{'ok':True}}
    def test_explicit_off_accepts_scanned_unsigned(self): release.validate_manifest(self.manifest(),'11','22','f'*40,False)
    def test_required_rejects_unsigned(self):
        with self.assertRaises(ValueError): release.validate_manifest(self.manifest(),'11','22','f'*40,True)
    def test_wrong_producer_rejected(self):
        with self.assertRaises(ValueError): release.validate_manifest(self.manifest(),'12','22','f'*40,False)
    def test_digest_syntax(self):
        for invalid in ('latest','sha256:abc','sha256:'+'z'*64,None):
            with self.assertRaises(ValueError): release.digest(invalid)
    def test_rendered_actor_migration_and_init_subjects(self):
        document={'spec':{'template':{'spec':{'containers':[{'image':'actor'},{'image':'migration'}],'initContainers':[{'image':'waiter'}]}}}}
        self.assertEqual(release.images([document]),{'actor','migration','waiter'})

    def test_runtime_accepts_index_or_platform_but_rejects_other_digest(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp); directory=root/'releases'; (directory/'service').mkdir(parents=True)
            manifest=self.manifest(); manifest['platforms']=[{'digest':'sha256:'+'b'*64}]
            release.write(directory/'service/release.json',manifest)
            release.write(root/'expected.all.json',[SUBJECT])
            def check(runtime):
                release.write(root/'pods.json',{'items':[{'spec':{'containers':[{'name':'service','image':SUBJECT}]},'status':{'containerStatuses':[{'name':'service','imageID':runtime}]}}]})
                release.deployed(SimpleNamespace(expected=root/'expected.all.json',pods=root/'pods.json',directory=directory))
            check(SUBJECT)
            check('containerd://sha256:'+'b'*64)
            with self.assertRaises(ValueError): check('containerd://sha256:'+'c'*64)

    def test_scanner_error_cannot_approve_even_with_report(self):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp); manifest=self.manifest(); manifest['state']='candidate'; manifest['platforms']=[{'digest':'sha256:'+'b'*64,'platform':{'os':'linux','architecture':'amd64'}}]
            release.write(root/'release.json',manifest); release.write(root/'exceptions.json',[])
            release.write(root/'scan-linux-amd64.json',self.report())
            with patch.object(release.subprocess,'run',return_value=SimpleNamespace(returncode=2)):
                with self.assertRaises(ValueError): release.scan(SimpleNamespace(release=root/'release.json',exceptions=root/'exceptions.json'))
            self.assertEqual(release.read(root/'release.json')['state'],'candidate')

if __name__=='__main__': unittest.main()
