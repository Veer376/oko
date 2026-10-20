"""Hermetic, raw schema2 cohort artifacts for acceptance-boundary tests."""
import copy
import json
from pathlib import Path
import subprocess
import sys

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'scripts'))
from cohort_authority import digest,recompute_rows
from comparison import record


def write(path,value):
    Path(path).write_text(json.dumps(value,indent=2)+'\n')


def cohort(folder,batch=0,phase='final',transport='cli',case='value',trace_transform=None):
    folder=Path(folder);folder.mkdir()
    config=dict(nativeTransport=transport,binaryPath='/candidate/helper',appPath='/candidate/Helper.app',homeDir='/candidate/home',socket='/candidate/socket',fixture='/candidate/Fixture.app')
    artifacts=[]
    for path,content in [(config['binaryPath'],b'helper'),(config['fixture']+'/Contents/MacOS/fixture',b'fixture')]+[(str(ROOT/'scripts/lib'/name),(ROOT/'scripts/lib'/name).read_bytes()) for name in ['cohort-analysis.mjs','native-cohort.mjs','cohort-initial-state.mjs']]:
        snapshot=folder/('artifact-'+str(len(artifacts)));snapshot.write_bytes(content)
        artifacts.append(dict(path=path,sha256=digest(snapshot),snapshot=str(snapshot)))
    identity=dict(schemaVersion=2,configuration=config,artifacts=sorted([{k:a[k] for k in ['path','sha256']} for a in artifacts],key=lambda a:a['path']))
    write(folder/'candidate-identity.json',identity)
    code="import{operationSource,setupSource}from "+json.dumps((ROOT/'scripts/lib/native-cohort.mjs').as_uri())+";process.stdout.write(JSON.stringify([operationSource(process.argv[1],10),setupSource(process.argv[2])]));"
    sources=json.loads(subprocess.check_output(['node','--input-type=module','-e',code,case,config['fixture']],text=True))
    for name,source in zip(['operation.js','setup.js'],sources):(folder/name).write_text(source)
    context=dict(caseId=case,phase=phase,batch=batch,count=10,nativeTransport=transport,fixture=config['fixture'],referenceBaseline='reference',candidateId=digest(folder/'candidate-identity.json'),artifacts=artifacts,helper_sha256=artifacts[0]['sha256'],fixture_sha256=artifacts[1]['sha256'],operationSha256=digest(folder/'operation.js'),setupSha256=digest(folder/'setup.js'))
    write(folder/'context.json',context)
    baseline='Cohort B: hello 👋 नमस्ते hello';length=len(baseline.encode('utf-16-le'))//2
    samples=[];trace=[]
    for n in range(10):
        start=10000+n*3000;end=start+10;observed=end+2;late_start=observed+1251;late_end=late_start+2
        samples.append([n,start,end,10,observed,None,dict(schema=2,lateWindowMs=1000,publicationAllowanceMs=250,quietStartedAt=observed,quietElapsedMs=1001,lateObservationStartedAt=late_start,lateObservedAt=late_end)])
        before=dict(pid=123,publishedAt=start-1,clockUptimeMs=start-1001,active=True,keyEventCount=0,keyEvents=[],mouseEventCount=0,mouseEvents=[],windows=[dict(title='A',windowId=1,text='sentinel',key=False,selection=[0,0],clicks=0,frame={'x':0},backingScale=2),dict(title='B',windowId=2,text=baseline,key=True,selection=[0,length],clicks=0,frame={'x':400},backingScale=2)])
        trace.append(before)
        for at in [end+1,late_start+1]:
            after=copy.deepcopy(before);after.update(publishedAt=at,clockUptimeMs=at-1000);after['windows'][1]['text']='Cohort result 👋 नमस्ते';trace.append(after)
    capture=dict(polls=30,readErrors=0,timedOut=False)
    if trace_transform is not None:trace=trace_transform(trace)
    for side in ['reference','candidate']:
        directory=folder/side;directory.mkdir()
        write(directory/'receipt.json',{'content':[{'type':'text','text':'CUA_NATIVE_COHORT '+json.dumps({'caseId':case,'samples':samples})}]})
        write(directory/'trace.json',trace);write(directory/'capture.json',capture)
        write(directory/'report.json',dict(returned=10,inputsUnchanged=True,capture=capture,trials=[]))
    analysis=folder/'analysis';analysis.mkdir()
    rows=recompute_rows(folder,context)
    for side in rows:
        for row in rows[side]:
            oracle=analysis/(side+'-'+str(row['index'])+'.json');write(oracle,row['oracle'])
            scenario=analysis/'scenario.json';write(scenario,row['scenario'])
            value=dict(reference_id='reference',candidate_id=context['candidateId'],side=side,phase=phase,trial_index=batch*10+row['index'],capture_authority='live-tool-receipt',timings=row['timings'],observations={'sample':str(oracle)},tool_receipt=str(folder/side/'receipt.json'))
            write(analysis/'input.json',value);record(scenario,analysis/'input.json',analysis/'paired-trials')
    files=['context.json','candidate-identity.json','operation.js','setup.js']+[side+'/'+name for side in ['reference','candidate'] for name in ['receipt.json','trace.json','report.json','capture.json']]
    write(analysis/'cohort-authority.json',dict(schemaVersion=2,cohort=str(folder.resolve()),candidateId=context['candidateId'],files=[dict(path=p,sha256=digest(folder/p)) for p in files]))
    write(folder/'current-analysis.json',dict(analysis=str(analysis)))
    return folder
