from pathlib import Path
import re
import unittest
import yaml

ROOT = Path(__file__).resolve().parents[2]


class GitHubPipelineTests(unittest.TestCase):
    def test_local_templates_exist_and_accept_parameters(self):
        def visit(node, source):
            if isinstance(node, list):
                for value in node: visit(value, source)
            elif isinstance(node, dict):
                if 'template' in node:
                    target = (source.parent / node['template']).resolve()
                    self.assertTrue(target.is_file(), f'{source}: {target}')
                    template = yaml.safe_load(target.read_text())
                    names = {p['name'] for p in template.get('parameters', [])}
                    self.assertFalse({key for key in node.get('parameters', {}) if not key.startswith('${{')} - names, f'{source}: unknown parameters for {target}')
                for value in node.values(): visit(value, source)
        for source in (ROOT/'pipelines').rglob('*.yml'):
            visit(yaml.safe_load(source.read_text()), source)

    def test_ci_paths_include_shared_inputs(self):
        for path in (ROOT/'pipelines').glob('ci-*.yml'):
            data = yaml.safe_load(path.read_text())
            self.assertEqual(data['pr']['branches']['include'], ['main', 'release/*'])
            self.assertEqual(data['trigger']['paths'], data['pr']['paths'])
            self.assertIn('pipelines/**', data['pr']['paths']['include'])
            if path.name != 'ci-targetinfrastructure.yml':
                for shared in ('global.json', 'src/Directory.Build.props', 'src/common/**', 'src/build/**'):
                    self.assertIn(shared, data['pr']['paths']['include'])

    def test_administrative_and_cd_pipelines_disable_pr_triggers(self):
        paths = list((ROOT/'pipelines').glob('cd-*.yml')) + list((ROOT/'pipelines').glob('setup-*.yml'))
        paths += [ROOT/'pipelines'/name for name in ('pr-cleanup.yml', 'sec-nightly.yml', 'demo-sign-pr.yml')]
        for path in paths:
            self.assertEqual(yaml.safe_load(path.read_text())['pr'], 'none', path)

    def test_cd_uses_producer_branch_and_commit(self):
        for path in (ROOT/'pipelines').glob('cd-*.yml'):
            text = path.read_text()
            self.assertNotIn('System.PullRequest.', text)
            self.assertNotIn("variables['Build.SourceBranchName']", text)
            self.assertIn('resources.pipeline.CIBuild.sourceBranch', text)
        self.assertIn('$(resources.pipeline.CIBuild.sourceCommit)', (ROOT/'pipelines/deploy/job-verifyprdeployment.yml').read_text())

    def test_no_azure_repos_pr_apis(self):
        for path in (ROOT/'pipelines').rglob('*.yml'):
            text = path.read_text()
            for obsolete in ('az repos ', '/_apis/git/', 'System.PullRequest.PullRequestId', 'System.PullRequest.PullRequestIteration', 'publisherId'):
                self.assertNotIn(obsolete, text, path)

    def test_cleanup_validates_closed_pr_and_removes_all_resources(self):
        text = (ROOT/'pipelines/pr-cleanup.yml').read_text()
        self.assertIn('github-pr.py validate-cleanup', text)
        self.assertIn('value: closed', text)
        for resource in ('step-deletedbazuresql.yml', 'step_deleteazuremanagedidentity.yml', 'namespace pr-$(validatedPullRequestId)'):
            self.assertIn(resource, text)
        self.assertEqual(text.count("condition: and(always(), eq(variables['prIdValidated'], 'true'))"), 4)

    def test_github_owns_codeql_and_dependabot(self):
        data = yaml.safe_load((ROOT/'pipelines/security/job-securityscan.yml').read_text())
        defaults = {p['name']: p.get('default') for p in data['parameters']}
        for name in ('runCodeQL', 'runDependencyCheck', 'publishSarif'):
            self.assertFalse(defaults[name])
        for path in (ROOT/'pipelines').glob('*.yml'):
            self.assertNotRegex(path.read_text(), r'(runCodeQL|runDependencyCheck|publishSarif): true')
        self.assertTrue((ROOT/'.github/workflows/codeql.yml').is_file())
        self.assertTrue((ROOT/'.github/dependabot.yml').is_file())

    def test_setup_only_references_existing_pipelines(self):
        data = yaml.safe_load((ROOT/'pipelines/setup-pipelines.yml').read_text())
        pipelines = next(p['default'] for p in data['parameters'] if p['name'] == 'pipelines')
        for pipeline in pipelines:
            self.assertTrue((ROOT/pipeline['yaml']).is_file())
        self.assertIn('sec-nightly', [p['name'] for p in pipelines])

    def test_only_unconditional_status_required_by_default(self):
        data = yaml.safe_load((ROOT/'pipelines/setup-github-branchprotection.yml').read_text())
        checks = next(p['default'] for p in data['parameters'] if p['name'] == 'requiredStatusChecks')
        self.assertEqual(checks, [{'context': 'fastfood-wi-content-check'}])


if __name__ == '__main__':
    unittest.main()
