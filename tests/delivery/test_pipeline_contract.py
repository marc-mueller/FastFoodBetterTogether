from pathlib import Path
import unittest
import yaml

ROOT=Path(__file__).resolve().parents[2]
class PipelineContractTests(unittest.TestCase):
    def test_all_service_pipelines_use_common_gate(self):
        for path in (ROOT/'pipelines').glob('ci-*.yml'):
            if path.name=='ci-targetinfrastructure.yml': continue
            data=yaml.safe_load(path.read_text())
            jobs=[job for job in data['jobs'] if job.get('template')=='build/job-buildcontainerizedservice.yml']
            self.assertEqual(len(jobs),1,path)
            for image in jobs[0]['parameters']['dockerImages']:
                self.assertIn('publishArtifacts',image)
            self.assertNotIn("@Pipelines",path.read_text())
    def test_failure_publication_and_gates(self):
        data=yaml.safe_load((ROOT/'pipelines/build/step-buildandpublishdockerimage.yml').read_text())
        source=str(data)
        self.assertIn('test-gate',source)
        self.assertIn('condition',source)
        self.assertIn('succeededOrFailed()',source)
        self.assertNotIn('continueOnError',source)
        self.assertIn('--target final',source)
        self.assertIn('--push',source)
        self.assertIn('release.py',source)
    def test_no_recursive_metadata_discovery(self):
        source=(ROOT/'pipelines/deploy/step-deployhelmchart.yml').read_text()
        self.assertNotIn('find "',source)
        self.assertIn('producerRun',source)
        self.assertIn('producerCommit',source)
    def test_every_final_image_depends_on_gate_except_migration(self):
        for path in (ROOT/'src/services').glob('*/*/Dockerfile'):
            if path.parent.name=='FinanceService.Db.Cli':continue
            source=path.read_text()
            self.assertIn('FROM test-gate AS publish',source,path)
            self.assertIn('COPY --from=publish',source,path)
            self.assertIn('FROM scratch AS test-results',source,path)
    def test_all_yaml_parses(self):
        for path in (ROOT/'pipelines').rglob('*.yml'):yaml.safe_load(path.read_text())
    def test_worker_publication_does_not_use_application_credentials(self):
        data=yaml.safe_load((ROOT/'infrastructure/BuildEnvironment/buildanddeploybuildenvimage.yml').read_text())
        registry=[v for v in data['variables'] if v.get('name')=='azureContainerRegistryServiceConnection']
        self.assertEqual(registry,[{'name':'azureContainerRegistryServiceConnection','value':'4taksDemoAcr'}])
    def test_azure_connection_is_resolved_at_pipeline_scope(self):
        # Stage-scoped groups are too late for service-connection authorization.
        # Model only root variable imports, using a synthetic Library value so
        # this contract can run without credentials or access to Azure DevOps.
        connection='fixture-arm-connection'
        def root_variables(path):
            values={}
            for entry in yaml.safe_load(path.read_text()).get('variables',[]):
                if 'template' in entry:
                    values.update(root_variables(path.parent/entry['template']))
                elif entry.get('group')=='fastfood-releasesecrets':
                    values['azureSubscription']=connection
                elif 'name' in entry and 'value' in entry:
                    values[entry['name']]=entry['value']
            return values
        consumers=[path for path in (ROOT/'pipelines').glob('*.yml')
                   if "AzureSubscription: '$(azureSubscription)'" in path.read_text()]
        self.assertTrue(consumers)
        for path in consumers:
            with self.subTest(pipeline=path.name):
                self.assertEqual(root_variables(path).get('azureSubscription'),connection,
                                 'Import fastfood-releasesecrets at pipeline scope after defaults')

if __name__=='__main__':unittest.main()
