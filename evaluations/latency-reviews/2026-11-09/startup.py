"""Press-to-listening analysis of the same frozen 35-invocation cohort."""
import collections
import csv
import json
from pathlib import Path
import statistics

ROOT=Path(__file__).resolve().parent
prior=json.loads((ROOT/'analysis.json').read_text())
voice={r['id']:r for r in prior['records'] if r['cohort']=='voice'}
groups=collections.defaultdict(list)
for path in (ROOT/'metadata-snapshot').glob('events-*.jsonl'):
    for line in path.read_text().splitlines():
        r=json.loads(line)
        if r['context'].get('interactionID') in voice:groups[r['context']['interactionID']].append(r)
def quantile(v,p):
    v=sorted(v);n=(len(v)-1)*p;lo=int(n);hi=min(lo+1,len(v)-1)
    return v[lo]+(v[hi]-v[lo])*(n-lo)
def stats(v):
    v=[x for x in v if x is not None]
    return {'n':len(v),'mean':statistics.mean(v),'median':statistics.median(v),'p90':quantile(v,.9),'p95':quantile(v,.95),'min':min(v),'max':max(v)} if v else {'n':0}
stages=[('prelude','press','permissionChecking'),('permission','permissionChecking','permissionGranted'),('routeWorker','permissionGranted','engineStarting'),('engine','engineStarting','engineStarted'),('chunk','engineStarted','firstFrames'),('state','firstFrames','listening')]
records=[]
for ident,rows in groups.items():
    rows.sort(key=lambda r:r['sequence'])
    first={}
    for r in rows:first.setdefault(r['event'],r)
    press=first['shortcutPressed']['elapsedMilliseconds']
    keys={'voicePreparing':'voicePreparing','permissionChecking':'microphonePermissionChecking','permissionGranted':'microphonePermissionGranted','engineStarting':'microphoneEngineStarting','engineStarted':'microphoneEngineStarted','firstFrames':'microphoneFirstFrames','firstSignal':'microphoneFirstSignal','transcriptionConnecting':'transcriptionConnecting','transcriptionConnected':'transcriptionConnected','release':'shortcutReleased','failure':'interactionFailed'}
    markers={'press':0}
    for key,name in keys.items():
        if name in first:markers[key]=first[name]['elapsedMilliseconds']-press
    for r in rows:
        if r['event']=='voicePhase' and r['details'].get('phase') in ['preparing','listening']:
            markers.setdefault(r['details']['phase'],r['elapsedMilliseconds']-press)
    metrics={key:markers.get(key) for key in ['preparing','permissionGranted','engineStarted','firstFrames','transcriptionConnected','listening']}
    for key,a,b in stages:metrics[key]=markers[b]-markers[a] if a in markers and b in markers else None
    audio=first['microphoneEngineStarting']['details'].get('audio',{})
    engine=audio.get('engine',{})
    record={'id':ident,'local':voice[ident]['local'],'outcome':voice[ident]['outcome'],'input':engine.get('defaultInput',{}).get('transport','unknown'),'output':engine.get('defaultOutput',{}).get('transport','unknown'),'markers':markers,'metrics':metrics}
    if 'listening' in markers:
        assert all(metrics[s[0]] is not None and metrics[s[0]]>=0 for s in stages)
        assert sum(metrics[s[0]] for s in stages)==markers['listening']
    records.append(record)
records.sort(key=lambda r:r['local'])
listening=[r for r in records if r['metrics']['listening'] is not None]
result={'scope':'Frozen 8–9 November cohort, 35 microphone-backed shortcuts; milliseconds from recorded press','attempts':len(records),'reachedListening':len(listening),'unreached':len(records)-len(listening),'metrics':{key:stats([r['metrics'][key] for r in records]) for key in records[0]['metrics']},'groups':{},'records':records}
for group in ['all','builtIn','bluetooth']:
    cohort=[r for r in listening if group=='all' or r['input']==group]
    result['groups'][group]={'n':len(cohort),'listening':stats([r['markers']['listening'] for r in cohort]),'firstFrames':stats([r['markers']['firstFrames'] for r in cohort]),'markers':{key:statistics.mean(r['markers'][key] for r in cohort) for key in ['press','permissionChecking','permissionGranted','engineStarting','engineStarted','firstFrames','transcriptionConnecting','transcriptionConnected','listening']},'stageMeans':{key:statistics.mean(r['metrics'][key] for r in cohort) for key,_,_ in stages}}
    assert abs(sum(result['groups'][group]['stageMeans'].values())-result['groups'][group]['listening']['mean'])<.001
(ROOT/'startup.json').write_text(json.dumps(result,indent=2)+'\n')
with (ROOT/'startup.csv').open('w') as f:
    fields=['id','local','input','output','outcome',*records[0]['metrics']]
    writer=csv.DictWriter(f,fieldnames=fields);writer.writeheader()
    for r in records:writer.writerow({k:v for k,v in {**r,**r['metrics']}.items() if k in fields})
lines=['# Press to listening — follow-up, 9 November 2026','','Same frozen snapshot and 35 real voice invocations as report.md. Current live metadata summary still lists the same latest interactions. New metrics include all invocations reaching listening, including four that later had no first speech, rather than only the 26 spoken invocations. No hardware, network inference or app actions were run.','','## Endpoint and correction','','Listening means the first voicePhase event with phase=listening, emitted after the display state is published. It does not timestamp pixels appearing or acoustic onset. Thirty attempts reach listening; five do not. Do not impute zero latency to those failures.','','Correction to the previous report: capturedFrames is updated by receiveWorkerEvent only when AudioSampleWorker publishes MicrophoneEvent.frames, after accumulating about 200 ms of converted samples. A capturedFrames=0 stop snapshot and missing microphoneFirstFrames mean no published chunk reached that boundary. They do not establish that the raw audio worker buffer was empty. This is verified in checkout 12b9d68, the same source revision used in the aggregate. The deployed binary revision remains unknown. The earlier empty-raw-capture inference was too strong.','','## Press-relative timing, milliseconds','','| Milestone | n | Mean | Median | P90 | P95 | Range |','| --- | ---: | ---: | ---: | ---: | ---: | --- |']
labels={'preparing':'Preparing state published','permissionGranted':'Permission granted marker','engineStarted':'Engine started (tap/engine setup complete)','firstFrames':'First published audio chunk','transcriptionConnected':'Transcriber connected','listening':'Listening state published'}
for key,label in labels.items():
    s=result['metrics'][key];lines.append(f"| {label} | {s['n']} | {s['mean']:.1f} | {s['median']:.1f} | {s['p90']:.1f} | {s['p95']:.1f} | {s['min']:.0f}–{s['max']:.0f} |")
lines+=['','## Additive startup breakdown — only the same 30 reached-listening attempts','','| Interval | Mean ms |','| --- | ---: |']
names={'prelude':'Press → permission check (scheduled startup/prelude)','permission':'Permission check → granted','routeWorker':'Granted → engine-starting (engine open, route settling, converter worker)','engine':'Engine-starting → started (tap install + prepare/start)','chunk':'Engine-started → first published chunk (hardware/convert/batch/scheduling)','state':'First chunk → listening (provider readiness/state publication)'}
for key,mean in result['groups']['all']['stageMeans'].items():lines.append(f'| {names[key]} | {mean:.1f} |')
lines+=['','Transcriber connection runs in parallel; do not add it to the sequential microphone chain. Engine open, route settling and converter-worker creation are bundled between existing markers. Native tap installation, prepare and start are also bundled. Hardware first sample, converter first output and first controller chunk are not separately timestamped. The source has a 200 ms publication threshold, but the measured engine→chunk interval also includes device delivery, conversion and scheduling; subtracting exactly 200 ms would not measure hardware latency.','','Current source imposes at least 250 ms stable route negotiation only when either default input or output is Bluetooth, within a 1.5 s readiness deadline. The logs do not isolate this wait from engine open/converter creation. These are source-derived behaviors, not controlled latency attribution.','','## Input transport cohorts','','| Input | Reached listening | Mean ms | Median ms | P90 ms | Range ms |','| --- | ---: | ---: | ---: | ---: | --- |']
for group in ['builtIn','bluetooth']:
    s=result['groups'][group]['listening'];lines.append(f"| {group} | {s['n']} | {s['mean']:.1f} | {s['median']:.1f} | {s['p90']:.1f} | {s['min']:.0f}–{s['max']:.0f} |")
lines+=['','Transport is observed input metadata, not a randomized experiment. Bluetooth invocations were earlier and confounded with session/build/device conditions. Physical key-down precedes recorded shortcutPressed by unmeasured polling/synchronous callback work (current poll interval 25 ms); no fixed correction is justified.','','## Why errors occur; what is established','','- Five short presses released 0.243–0.547 s after recorded press, 0–107 ms after engineStarted. None reached the first published chunk/listening marker. All were labelled localInference. This supports a startup/release ordering and reporting problem, not a verified local-model inference defect. Raw final clip frame count, deployed binary identity, provider finish outcome and exact exception origin are missing. Reproduce with a deterministic recorder/connector fixture around readiness, first chunk and release; verify cancellation and truthful classification without requiring extra speech.','- CAA6DFBF reached listening normally and failed much later at the former 120-second recording limit. It is unrelated to startup latency. Source removes that limit; signed deployed acceptance was not run.','- Native CUA refusal, unknown delivery and JS rejection are separate tool/execution failures. Metadata does not establish one underlying UI cause for all of them.','- D8F0885F reached listening in 826 ms and then had a long post-dispatch wait. The earlier detailed case report attributes 260.073 s to a reused Responses WebSocket before OS error 49 and reconnect; original database rows are no longer retained. Underlying OS/network/socket trigger remains unknown.','','## Codex integration judgment','','The product needs persistent conversations, tool execution, interruption and truthful progress. Codex app-server supplies those boundaries; official OpenAI documentation describes that intended use: https://developers.openai.com/blog/codex-as-a-platform. This makes using it a reasonable architectural choice. One transport outlier does not establish that replacing the harness improves tail latency.','','The observed product weakness is an acknowledged turn that can remain silent/working for minutes without a bounded first-progress policy or visibility into transport retry. CodexClient.swift times out outstanding RPC replies; after turn/start acknowledges, run() waits on active.waiter for turn completion without a separate first-provider-event watchdog. A turn/start deadline therefore cannot bound this observed silent period. Provider transport recovery lives below the app-server protocol.','','My recommendation is to retain Codex for now and verify bounded silent-start recovery and meaningful progress before considering a harness replacement. A direct Responses client would give ownership of connection/timeout/reconnect policy, while making the app own conversation/tool-loop/lifecycle correctness. It would still use a network transport; no present measurement proves it faster or more reliable. Do not automatically resend a turn after dispatch: lost acknowledgment/output can conceal tool effects. Test stale/silent connections, slow legitimate starts, interruption and unknown delivery before choosing a policy.','','The current Responses WebSocket guide documents reconnection/recovery: https://developers.openai.com/api/docs/guides/websocket-mode. It is current product guidance, not proof of the pinned 0.157.0 runtime’s behavior or this historical error cause. No fixed timeout or automatic replay policy is proposed as already validated.','','## Each invocation','','| ID | IST start | Input | Engine started ms | First chunk ms | Listening ms |','| --- | --- | --- | ---: | ---: | ---: |']
for r in records:
    def value(key):return '—' if r['metrics'].get(key) is None else str(r['metrics'][key])
    lines.append(f"| {r['id'][:8]} | {r['local']} | {r['input']} | {value('engineStarted')} | {value('firstFrames')} | {value('listening')} |")
lines+=['','Verified offline: same-launch monotonic differences, first occurrences, 35/30/5 cohort reconciliation and additive stage identities. Visual span geometry/selection checks are separate from native UI rendering. No production source changes, signed app/hardware tests or transport recovery experiment.','']
(ROOT/'startup-report.md').write_text('\n'.join(lines))
print(json.dumps({k:v for k,v in result.items() if k!='records'},indent=2))
