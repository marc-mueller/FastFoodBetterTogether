#!/usr/bin/env python3
"""Scoped ACR tokens go directly from memory to protected DevOps endpoints."""
import argparse
import json
from pathlib import Path
from azure import CONFIG as c, ROOT, DevOps, az, save_public
import importlib.util

spec = importlib.util.spec_from_file_location('signing_setup', Path(__file__).with_name('configure-signing.py'))
signing = importlib.util.module_from_spec(spec); spec.loader.exec_module(signing)

def main():
    parser=argparse.ArgumentParser();parser.add_argument('--apply',action='store_true',required=True);parser.parse_args()
    api=DevOps(); endpoints=api.request('_apis/serviceendpoint/endpoints?api-version=7.1')['value']
    definitions=api.request('_apis/build/definitions?api-version=7.1')['value']; ids={x['name']:x['id'] for x in definitions}
    images=list(json.loads((ROOT/'src/build/images.json').read_text()))
    workers=['fastfood-buildenv','fastfood-buildenv-playwright']
    ci=[ids[n] for n in signing.CI_NAMES]
    fastfood=[x['id'] for x in definitions if x['path'].startswith('\\Fastfood')]
    demo=ids['demo-sign-pr']
    specs={
      'fastfood-registry-reader': {'read':images+workers+['pr/*','buildcache'], 'write':[], 'pipelines':fastfood},
      'fastfood-pr-publisher': {'read':workers+['buildcache'], 'write':['pr/*'], 'pipelines':ci},
      'fastfood-build-publisher': {'read':workers, 'write':images+['buildcache'], 'pipelines':ci},
      'fastfood-pr-demo-publisher': {'read':workers, 'write':['pr/*'], 'pipelines':[demo]}
    }
    maps=az('acr','scope-map','list','--registry',c['registry']);tokens=az('acr','token','list','--registry',c['registry'])
    results=[]
    for name,config in specs.items():
        expected=sorted('repositories/'+repo+'/'+action for repo in config['read']+config['write'] for action in
                        (['content/read','metadata/read','content/write'] if repo in config['write'] else ['content/read','metadata/read']))
        scope=next((x for x in maps if x['name']==name),None)
        if scope: assert sorted(scope['actions'])==expected,'Existing scope map differs; review before changing permissions'
        else:
            args=['acr','scope-map','create','--registry',c['registry'],'--name',name,'--description','FastFood scoped '+name]
            for repo in config['read']:args+=['--repository',repo,'content/read','metadata/read']
            for repo in config['write']:args+=['--repository',repo,'content/read','metadata/read','content/write']
            scope=az(*args)
        token=next((x for x in tokens if x['name']==name),None)
        if token: assert token['scopeMapId'].lower()==scope['id'].lower(),'Existing token scope mismatch'
        else:token=az('acr','token','create','--registry',c['registry'],'--name',name,'--scope-map',name,'--no-passwords')
        endpoint=next((x for x in endpoints if x['name']==name),None)
        if not endpoint:
            credential=az('acr','token','credential','generate','--registry',c['registry'],'--name',name,'--password1','--expiration-in-days','180')
            password=credential['passwords'][0]['value']
            endpoint=api.request('_apis/serviceendpoint/endpoints?api-version=7.1','POST',
               {'name':name,'type':'dockerregistry','url':'https://'+c['registry']+'.azurecr.io','isShared':False,'isReady':True,
                'description':'FastFood repository-scoped ACR token; rotate password1 before 180-day expiry.',
                'authorization':{'scheme':'UsernamePassword','parameters':{'registry':'https://'+c['registry']+'.azurecr.io','username':name,'password':password}},
                'data':{'registrytype':'Others'},
                'serviceEndpointProjectReferences':[{'projectReference':{'id':c['projectId'],'name':c['project']},'name':name}]})
            del password, credential
        if name=='fastfood-build-publisher':signing.protect(api,endpoint,'refs/heads/main,refs/heads/release/*')
        if name=='fastfood-pr-demo-publisher':signing.protect(api,endpoint,'refs/heads/main')
        signing.authorize(api,endpoint,config['pipelines'])
        token=az('acr','token','show','--registry',c['registry'],'--name',name)
        results.append({'name':name,'serviceConnectionId':endpoint['id'],'scopeMapId':scope['id'],'read':config['read'],'write':config['write'],
                        'credentialExpires':[p['expiry'] for p in token.get('credentials',{}).get('passwords',[]) if p.get('expiry')]})
        print('Configured scoped registry connection:',name,flush=True)
    save_public(Path(__file__).parent/'aksdemo-registry-state.json',results)
    # The old shared connection also serves other demos. Restrict only FastFood
    # pipeline grants; preserve unrelated users and unrelated pipeline grants.
    old=next(x for x in endpoints if x['name']=='4taksDemoAcr')
    path='_apis/pipelines/pipelinepermissions/endpoint/'+old['id']+'?api-version=7.1-preview.1'
    permissions=api.request(path)
    assert not permissions.get('allPipelines',{}).get('authorized'), 'Old connection has open access; operator review required'
    revoked=[{'id':i,'authorized':False} for i in fastfood if i != ids.get('buildanddeploybuildenvimage')]
    api.request(path,'PATCH',{'pipelines':revoked})
    print('Removed FastFood runtime pipeline grants from old broad ACR connection; preserved worker publisher and other demos.')

if __name__=='__main__':main()
