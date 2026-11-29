import os
from pathlib import Path
import subprocess
import tempfile
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[2]
TEMPLATE = ROOT / 'pipelines/general/step-tokenizer.yml'


class TokenizerTests(unittest.TestCase):
    def tokenize(self, contents, variables):
        script = yaml.safe_load(TEMPLATE.read_text())['steps'][0]['script']
        with tempfile.TemporaryDirectory() as directory:
            values = Path(directory) / 'values.yml'
            values.write_text(contents)
            script = script.replace('${{ parameters.filePattern }}', str(values))
            result = subprocess.run(
                ['bash', '-c', script], cwd=directory,
                env={'PATH': os.environ['PATH'], **variables},
                capture_output=True, text=True,
            )
            return result, values.read_text()

    def test_stable_order_baseline_removes_empty_prefix(self):
        # Use the real PR overlay and the initializer's stable-tag preparation.
        contents = (ROOT / 'pipelines/config/pr/order/values.yml').read_text()
        for token in ('__imageDigest__', '__actorsImageDigest__'):
            contents = contents.replace(token, '""')
        result, output = self.tokenize(contents, {
            'AZURECONTAINERREGISTRY': '4taksdemoacr.azurecr.io',
            'IMAGEREPOSITORYPREFIX': '',
            'ARTIFACTVERSION': '0.0.1',
        })
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn('__', output)
        values = yaml.safe_load(output)
        for image, name in ((values['image'], 'orderservice'),
                            (values['orderserviceactors']['image'], 'orderservice-actors')):
            self.assertEqual(image['repository'], f'4taksdemoacr.azurecr.io/{name}')
            self.assertEqual(image['tag'], '0.0.1')
            self.assertEqual(image['digest'], '')

    def test_candidate_prefix_is_preserved(self):
        result, output = self.tokenize('__imageRepositoryPrefix__orderservice', {
            'IMAGEREPOSITORYPREFIX': 'pr/',
        })
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(output, 'pr/orderservice')

    def test_explicit_empty_value_takes_precedence_over_uppercase(self):
        result, output = self.tokenize('__imageRepositoryPrefix__orderservice', {
            'imageRepositoryPrefix': '', 'IMAGEREPOSITORYPREFIX': 'pr/',
        })
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(output, 'orderservice')

    def test_missing_variable_fails_before_deployment(self):
        result, _ = self.tokenize('__imageRepositoryPrefix__orderservice', {})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('No environment variable found for __imageRepositoryPrefix__', result.stderr)

    def test_secret_metacharacters_are_literal_and_not_logged(self):
        secret = 'demo/$value&\\path;$(touch unexpected);`touch unexpected`'
        result, output = self.tokenize('__secretValue__', {'secretValue': secret})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(output, secret)
        self.assertNotIn(secret, result.stdout + result.stderr)

    def test_no_tokens_is_successful(self):
        result, output = self.tokenize('repository: stable/orderservice\n', {})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(output, 'repository: stable/orderservice\n')


class InitializerRetryTests(unittest.TestCase):
    def check_releases(self, helm):
        pipeline = yaml.safe_load((ROOT / 'pipelines/pr-initialize.yml').read_text())
        steps = pipeline['stages'][0]['jobs'][0]['strategy']['runOnce']['deploy']['steps']
        script = next(step['bash'] for step in steps
                      if step.get('displayName') == 'Check Existing Helm Releases')
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / 'helm'
            executable.write_text('#!/bin/bash\n' + helm)
            executable.chmod(0o755)
            return subprocess.run(
                ['bash', '-c', script.replace('$(namespace)', 'pr-341')],
                env={'PATH': directory + os.pathsep + os.environ['PATH']},
                capture_output=True, text=True,
            )

    def test_failed_release_is_retried_and_deployed_release_is_kept(self):
        result = self.check_releases('''
case " $* " in
  *" --deployed "*) echo daprenv ;;
  *) printf 'daprenv\\norderservice\\n' ;;
esac
''')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('variable=daprenv_EXISTS]true', result.stdout)
        self.assertIn('variable=orderservice_EXISTS]false', result.stdout)

    def test_cluster_query_failure_stops_initialization(self):
        result = self.check_releases('exit 1\n')
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('##vso[task.setvariable', result.stdout)


if __name__ == '__main__':
    unittest.main()
