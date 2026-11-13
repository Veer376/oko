"""Offline analysis of the CLI's frozen, metadata-only diagnostic bundle."""
import collections
import csv
import datetime as dt
import importlib.util
import json
import math
from pathlib import Path
import statistics as st
from zoneinfo import ZoneInfo

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
spec = importlib.util.spec_from_file_location('diagnostics', REPO / '.agents/skills/diagnose/scripts/diagnostics.py')
reader = importlib.util.module_from_spec(spec)
spec.loader.exec_module(reader)
bundle = HERE / 'metadata-snapshot'
manifest = json.loads((bundle / 'manifest.json').read_text())
rows = [json.loads(line) for path in bundle.glob('events-*.jsonl') for line in path.read_text().splitlines()]
# Existing CLI omits newer fixed enums (localInference, openai-native, high).
# Supplement ONLY these source-owned enums from the exact committed watermarks.
# Never read captured content, prompts, stderr, AX trees, screenshots or audio.
extra_path = HERE / 'supplemental-enums.json'
if extra_path.exists():
    supplemental = json.loads(extra_path.read_text())
else:
    supplemental = []
    for item in manifest['sourceWatermarks']:
        data = reader.read_file(reader.DEFAULT_ROOT, item['file'], item['bytes'])
        for line in data.splitlines():
            raw = json.loads(line)
            enum = {}
            if raw.get('failure') in {'localInference', 'localModelMissing', 'localModelLoad', 'localTimeout', 'localBacklog', 'recordingLimit'}:
                enum['failure'] = raw['failure']
            c = raw.get('details', {}).get('codex', {})
            if c.get('model') in {'openai-native', 'custom-api', 'ollama-local', 'gpt-6-luna', 'cliproxyapi'}:
                enum['codex'] = {'model': c['model']}
                if c.get('effort') in {'none', 'minimal', 'low', 'medium', 'high'}:
                    enum['codex']['effort'] = c['effort']
                if type(c.get('warm')) is bool:
                    enum['codex']['warm'] = c['warm']
            if enum:
                supplemental.append({'launchID': raw['context']['launchID'], 'sequence': raw['sequence'], **enum})
    extra_path.write_text(json.dumps(supplemental, indent=2) + '\n')
extras = {(r['launchID'], r['sequence']): r for r in supplemental}
for r in rows:
    extra = extras.get((r['context']['launchID'], r['sequence']), {})
    if 'failure' in extra: r['failure'] = extra['failure']
    if 'codex' in extra: r['details']['codex'] = extra['codex']
groups = collections.defaultdict(list)
for r in rows:
    if i := r['context'].get('interactionID'): groups[i].append(r)

# Two identical 41-interaction fixture signatures, matching AppCoordinator tests:
# 37 shortcut starts each, no microphone lifecycle, mocked millisecond completions.
# No runtime-kind field exists, so their test attribution is source-supported.
fixture_launches = {'4B9C2DAA-6B0C-4E3B-947C-8859483CDAAA', 'F38E930B-5C2E-45BE-AA47-850CAE3CC0A8'}
def quantile(a, p):
    a = sorted(a)
    if not a: return None
    n = (len(a)-1)*p; lo = math.floor(n); hi = math.ceil(n)
    return a[lo] + (a[hi]-a[lo])*(n-lo)
def stats(a):
    a = [v for v in a if v is not None]
    return {'n': len(a), 'mean': st.mean(a), 'median': st.median(a), 'p90': quantile(a, .9), 'p95': quantile(a, .95), 'min': min(a), 'max': max(a)} if a else {'n': 0}
records = []
for i, rs in groups.items():
    rs.sort(key=lambda r: (r['context']['launchID'], r.get('sequence', 0)))
    launch = rs[0]['context']['launchID']
    first = {}
    for r in rs: first.setdefault(r['event'], r)
    def event(name): return first.get(name)
    def stamp(name): return first[name]['elapsedMilliseconds'] if name in first else None
    def delta(a, b):
        x, y = stamp(a), stamp(b)
        return (y-x)/1000 if x is not None and y is not None else None
    origin = 'shortcut' if event('shortcutPressed') else 'manual' if event('manualStart') else 'other'
    cohort = 'fixture-like' if launch in fixture_launches else 'voice' if event('voicePreparing') else 'other-or-partial'
    start = event('shortcutPressed') or event('manualStart') or event('interactionStarted') or rs[0]
    t0 = start['elapsedMilliseconds']
    markers = {n: round((r['elapsedMilliseconds']-t0)/1000, 3) for n, r in first.items()}
    fail = [r for r in rs if r['event']=='interactionFailed']
    if cohort == 'fixture-like': outcome = 'fixture-like'
    elif fail: outcome = 'failed:' + fail[0].get('failure', 'unclassified')
    elif event('playbackStarted'): outcome = 'playback-started'
    elif any(r['event']=='runEnded' and r['details'].get('outcome')=='cancelled' for r in rs): outcome = 'cancelled-before-speech'
    elif event('speechCancelled'): outcome = 'speech-cancelled-before-audio'
    elif event('submissionAccepted') and not event('runStarted'): outcome = 'accepted-without-own-run'
    elif event('interactionCompleted'): outcome = 'completed-no-playback'
    elif event('interactionCancelled'): outcome = 'cancelled'
    else: outcome = 'incomplete-or-monitor'
    c = next((r['details']['codex'] for r in rs if r['details'].get('codex')), {})
    fields = {
        'hold': delta(start['event'], 'shortcutReleased' if origin=='shortcut' else 'manualStop'),
        'mic_ready': delta(start['event'], 'microphoneFirstFrames'),
        'stt_connect': delta('transcriptionConnecting', 'transcriptionConnected'),
        'finalize': delta('shortcutReleased' if origin=='shortcut' else 'manualStop', 'transcriptionCompleted'),
        'handoff': delta('transcriptionCompleted', 'codexSubmitted'),
        'setup_after_submit': delta('codexSubmitted', 'inputDispatched'),
        'dispatch_to_phrase': delta('inputDispatched', 'speechFirstPhraseReady'),
        'phrase_to_audio': delta('speechFirstPhraseReady', 'speechFirstAudio'),
        'audio_to_play': delta('speechFirstAudio', 'playbackStarted'),
        'press_to_audio': delta(start['event'], 'speechFirstAudio'),
        'press_to_play': delta(start['event'], 'playbackStarted'),
        'release_to_play': delta('shortcutReleased' if origin=='shortcut' else 'manualStop', 'playbackStarted'),
        'submit_to_token': delta('codexSubmitted', 'codexFirstToken'),
        'tts_preparation': delta('synthesisConnected', 'speechPreparationCompleted'),
        'failure_after_press': delta(start['event'], 'interactionFailed'),
    }
    tool_fails = [r for r in rs if r['event']=='toolFailed']
    records.append({'id': i, 'launch': launch, 'cohort': cohort, 'origin': origin,
        'at': start['timestamp'], 'local': dt.datetime.fromisoformat(start['timestamp']).astimezone(ZoneInfo('Asia/Kolkata')).strftime('%d %b %H:%M:%S'),
        'outcome': outcome, 'model': c, 'events': len(rs), 'markers': markers, 'metrics': fields,
        'tool_failures': len(tool_fails), 'tool_calls': sum(r['event']=='toolReceived' for r in rs),
        'failed_delivery': [r['details'].get('computerUse', {}) for r in rs if r['event']=='computerUseResponseReceived' and r['details'].get('outcome')=='failed'],
        'failure_audio': next((r['details'].get('audio') for r in rs if r['event']=='microphoneEngineStopped'), None)})
records.sort(key=lambda r:r['at'])
voice = [r for r in records if r['cohort']=='voice' and r['origin']=='shortcut']
spoken = [r for r in voice if r['metrics']['press_to_play'] is not None]
complete = [r for r in spoken if all(r['metrics'][k] is not None for k in ['hold','finalize','handoff','setup_after_submit','dispatch_to_phrase','phrase_to_audio','audio_to_play'])]
result = {'createdAt': manifest['createdAt'], 'events': len(rows), 'range': [rows[0]['timestamp'], rows[-1]['timestamp']],
    'interactions': len(records), 'cohorts': dict(collections.Counter(r['cohort'] for r in records)),
    'voice_outcomes': dict(collections.Counter(r['outcome'] for r in voice)),
    'metrics': {k:stats([r['metrics'][k] for r in spoken]) for k in spoken[0]['metrics']},
    'without_extreme': {k:stats([r['metrics'][k] for r in spoken if not r['id'].startswith('D8F0885F')]) for k in ['press_to_play','release_to_play']},
    'complete_pipeline_n': len(complete),
    'pipeline_means': {k:st.mean(r['metrics'][k] for r in complete) for k in ['hold','finalize','handoff','setup_after_submit','dispatch_to_phrase','phrase_to_audio','audio_to_play']},
    'daily': {}, 'records': records}
for day in ['08 Nov','09 Nov']:
    v = [r for r in voice if r['local'].startswith(day)]
    result['daily'][day] = {'invocations':len(v),'outcomes':dict(collections.Counter(r['outcome'] for r in v)), **{k:stats([r['metrics'][k] for r in v]) for k in ['press_to_play','release_to_play']}}
assert len(records)==sum(result['cohorts'].values())
assert len(voice)==sum(result['voice_outcomes'].values())
for r in complete:
    assert abs(sum(r['metrics'][k] for k in result['pipeline_means'])-r['metrics']['press_to_play'])<.005
(HERE/'analysis.json').write_text(json.dumps(result,indent=2)+'\n')
with (HERE/'interactions.csv').open('w') as f:
    fields=['id','launch','cohort','origin','local','outcome','tool_calls','tool_failures',*spoken[0]['metrics']]
    w=csv.DictWriter(f,fieldnames=fields);w.writeheader()
    for r in records:w.writerow({k:v for k,v in {**r,**r['metrics']}.items() if k in fields})
print(json.dumps({k:v for k,v in result.items() if k!='records'},indent=2))
