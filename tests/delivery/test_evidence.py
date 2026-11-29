import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
GATE = ROOT/'src/build/Evidence/bin/Release/net11.0/Evidence.dll'
TRX = '''<TestRun xmlns="http://microsoft.com/schemas/VisualStudio/TeamTest/2010"><Results><UnitTestResult testId="one" outcome="Passed" /></Results><TestDefinitions><UnitTest id="one" storage="Suite.dll" /></TestDefinitions><ResultSummary outcome="Completed"><Counters total="1" executed="1" passed="1" failed="0" notExecuted="0" /></ResultSummary></TestRun>'''
COVERAGE = '<coverage lines-valid="1"><packages><package><classes><class name="Service" /></classes></package></packages></coverage>'

class EvidenceTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.catalog = self.root/'catalog.json'
        self.catalog.write_text(json.dumps({'image': {'suites': [{'id':'first','kind':'trx','project':'Suite.csproj'}, {'id':'second','kind':'trx','project':'Suite.csproj'}]}}))
        for suite in ('first','second'):
            p=self.root/suite; p.mkdir()
            (p/'status.json').write_text(json.dumps({'id':suite,'project':'Suite.csproj','run':'current','exitCode':0,'started':'2026-11-17T10:00:00Z','completed':'2026-11-17T10:00:01Z'}))
            (p/'test.log').write_text('One test passed')
            (p/'results.trx').write_text(TRX)
            (p/'coverage.xml').write_text(COVERAGE)

    def gate(self, success=False):
        result=subprocess.run(['dotnet',str(GATE),'verify',str(self.catalog),'image',str(self.root),'current'],capture_output=True,text=True)
        self.assertEqual(result.returncode,0 if success else 1,result.stdout+result.stderr)

    def test_valid_multisuite(self): self.gate(True)
    def test_failed_suite(self):
        p=self.root/'first/results.trx'; p.write_text(TRX.replace('passed="1" failed="0"','passed="0" failed="1"')); self.gate()
    def test_zero_tests(self):
        (self.root/'first/results.trx').write_text(TRX.replace('="1"','="0"')); self.gate()
    def test_missing_report(self): (self.root/'first/results.trx').unlink(); self.gate()
    def test_empty_report(self): (self.root/'first/results.trx').write_text(''); self.gate()
    def test_malformed_report(self): (self.root/'first/results.trx').write_text('<TestRun>'); self.gate()
    def test_incomplete_multisuite(self): shutil.rmtree(self.root/'second'); self.gate()
    def test_incomplete_counters(self):
        (self.root/'first/results.trx').write_text(TRX.replace('total="1"','total="2"')); self.gate()
    def test_wrong_identity(self):
        (self.root/'first/results.trx').write_text(TRX.replace('Suite.dll','Other.dll')); self.gate()
    def test_missing_coverage(self): (self.root/'first/coverage.xml').unlink(); self.gate()
    def test_stale_run(self):
        p=self.root/'first/status.json'; p.write_text(p.read_text().replace('current','previous')); self.gate()
    def test_original_failure_status(self):
        p=self.root/'first/status.json'; p.write_text(p.read_text().replace('"exitCode": 0','"exitCode": 12')); self.gate()
    def test_collector_continues_after_failure(self):
        # Both intentionally absent test projects fail as real child processes.
        output=self.root/'collected'
        env=os.environ.copy()
        result=subprocess.run([shutil.which('dotnet'),str(GATE),'collect',str(self.catalog),'image',str(output),'current'],env=env,capture_output=True,text=True)
        self.assertEqual(result.returncode,0,result.stderr)
        for suite in ('first','second'):
            self.assertEqual(json.loads((output/suite/'status.json').read_text())['exitCode'],1)
            self.assertTrue((output/suite/'test.log').read_text().strip())

if __name__ == '__main__': unittest.main()
