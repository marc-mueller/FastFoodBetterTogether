import importlib.util
import os
from pathlib import Path
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('github_pr', ROOT/'pipelines/scripts/github-pr.py')
pr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pr)

HEAD = 'a' * 40
MERGE = 'b' * 40
ENV = {
    'BUILD_REPOSITORY_NAME': 'example/fastfood', 'GITHUB_TOKEN': 'test-token',
    'FASTFOOD_PR_NUMBER': '42', 'FASTFOOD_COMMIT': MERGE,
    'FASTFOOD_CONTEXT': 'pr-deployment-order', 'FASTFOOD_STATUS': 'succeeded',
    'FASTFOOD_DESCRIPTION': 'Tests passed', 'SYSTEM_TEAMFOUNDATIONCOLLECTIONURI': 'https://dev.azure.com/example/',
    'SYSTEM_TEAMPROJECT': 'Demo project', 'BUILD_BUILDID': '123', 'SYSTEM_ACCESSTOKEN': 'boards-token',
}


class GitHubPRTests(unittest.TestCase):
    def setUp(self):
        self.environment = patch.dict(os.environ, ENV, clear=True)
        self.environment.start()
        self.addCleanup(self.environment.stop)
        self.client = pr.GitHub()
        self.pull = {'head': {'sha': HEAD}, 'state': 'open', 'body': 'Fixes AB#12',
                     'base': {'repo': {'full_name': 'example/fastfood'}}}

    def test_cd_merge_result_targets_tested_head(self):
        self.client.api = Mock(side_effect=[self.pull, {'parents': [{'sha': 'c'*40}, {'sha': HEAD}]}, {}])
        pr.set_status(self.client)
        path, payload = self.client.api.call_args.args
        self.assertEqual(path, '/statuses/' + HEAD)
        self.assertEqual(payload['state'], 'success')
        self.assertIn('Demo%20project', payload['target_url'])

    def test_old_run_cannot_mark_new_head_successful(self):
        self.client.api = Mock(side_effect=[self.pull, {'parents': [{'sha': 'c'*40}, {'sha': 'd'*40}]}])
        pr.set_status(self.client)
        self.assertEqual(self.client.api.call_count, 2)

    def test_direct_head_result_does_not_need_merge_lookup(self):
        os.environ['FASTFOOD_COMMIT'] = HEAD
        self.client.api = Mock(side_effect=[self.pull, {}])
        pr.set_status(self.client)
        self.assertEqual(self.client.api.call_args.args[0], '/statuses/' + HEAD)

    def test_failed_and_unresolved_results_fail_closed(self):
        for state in ('failed', 'canceled', 'skipped', 'SucceededWithIssues', '$(SystemTestsState)'):
            self.assertEqual(pr.github_state(state), 'failure')
        self.assertEqual(pr.github_state('inProgress'), 'pending')

    def test_work_item_references_and_empty_html(self):
        self.assertEqual(pr.work_item_ids('Fixes AB#123, AB#7 and AB#123; GH#9 AB#0'), [7, 123])
        self.assertFalse(pr.has_description('<div>&nbsp;<br></div>'))
        self.assertTrue(pr.has_description('<p>Prepare the order</p>'))

    def test_missing_reference_fails_and_reports_failure(self):
        self.pull['body'] = 'No work item'
        self.client.pull = Mock(return_value=self.pull)
        with patch.object(pr, 'set_status') as status, self.assertRaises(ValueError):
            pr.check_work_items(self.client)
        self.assertEqual(status.call_args.args[1], 'failure')

    def test_boards_api_receives_reference_from_github_description(self):
        self.client.pull = Mock(return_value=self.pull)
        with patch.object(pr, 'request_json', return_value={'fields': {'System.Description': '<p>Done</p>'}}) as api, patch.object(pr, 'set_status') as status:
            pr.check_work_items(self.client)
        self.assertIn('/Demo%20project/_apis/wit/workitems/12?', api.call_args.args[0])
        self.assertEqual(status.call_args.args[1], 'success')

    def test_empty_work_item_description_fails(self):
        self.client.pull = Mock(return_value=self.pull)
        with patch.object(pr, 'request_json', return_value={'fields': {'System.Description': '<br>'}}), patch.object(pr, 'set_status') as status, self.assertRaises(ValueError):
            pr.check_work_items(self.client)
        self.assertEqual(status.call_args.args[1], 'failure')

    def test_description_edit_checks_current_head_not_default_branch_commit(self):
        os.environ['FASTFOOD_METADATA_ONLY'] = 'true'
        self.client.pull = Mock(return_value=self.pull)
        self.client.api = Mock(return_value={})
        with patch.object(pr, 'request_json', return_value={'fields': {'System.Description': 'Ready'}}):
            pr.check_work_items(self.client)
        self.assertEqual(self.client.api.call_args.args[0], '/statuses/' + HEAD)
        self.assertEqual(self.client.api.call_args.args[1]['state'], 'success')

    def test_cleanup_refuses_open_or_foreign_pr(self):
        self.client.pull = Mock(return_value=self.pull)
        with self.assertRaises(ValueError):
            pr.validate_cleanup(self.client)
        self.pull['state'] = 'closed'
        self.pull['base']['repo']['full_name'] = 'other/repo'
        with self.assertRaises(ValueError):
            pr.validate_cleanup(self.client)

    def test_closed_pr_enables_cleanup(self):
        self.pull['state'] = 'closed'
        self.client.pull = Mock(return_value=self.pull)
        with patch('builtins.print') as output:
            pr.validate_cleanup(self.client)
        self.assertIn('validatedPullRequestId]42', output.call_args_list[0].args[0])

    def test_invalid_identifiers_rejected(self):
        for value in ('', '$(undefined)', '0', '-1', '42; echo bad'):
            with patch.dict(os.environ, {'FASTFOOD_PR_NUMBER': value}), self.assertRaises(ValueError):
                pr.GitHub()

    def test_duplicate_comment_found_on_second_page(self):
        os.environ.update(FASTFOOD_COMMENT_MARKER='environment', FASTFOOD_SKIP_EXISTING='True')
        self.client.api = Mock(side_effect=[[{'body': 'other'}] * 100, [{'body': '<!-- environment -->'}]])
        pr.add_comment(self.client)
        self.assertEqual(self.client.api.call_count, 2)

    def test_comment_content_is_json_data(self):
        body = '"quoted" $(do-not-execute)\nURLs and apostrophes: it\'s ready'
        os.environ.update(FASTFOOD_COMMENT_MARKER='environment', FASTFOOD_COMMENT=body)
        self.client.api = Mock(return_value={})
        pr.add_comment(self.client)
        self.assertEqual(self.client.api.call_args.args[1]['body'], body+'\n\n<!-- environment -->')


if __name__ == '__main__':
    unittest.main()
