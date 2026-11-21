import assert from 'node:assert/strict';
import { test } from 'node:test';
import { mkdtemp, mkdir, rm, symlink, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { internal, liveActivity, normalizeDetail, overview, traceDetail, verifiedFixture } from '../server/data.ts';
import type { TraceListItem } from '../src/types.ts';

const fixed: TraceListItem = {
  id: 'repeat-1', interactionId: '11111111-1111-4111-8111-111111111111',
  title: 'Click A', source: 'repeatability', outcome: 'verified', coverage: 'complete',
  durationMs: 10000, durationKind: 'fixture effect', timestamp: null, toolCount: 1,
  summary: 'Fixture state independently checked.',
};

test('source fields with captured content never reach the normalized trace', () => {
  const fixture = {
    interactionEvents: [
      { event: 'runStarted', details: { durationMS: 24, phase: 'running', prompt: 'PRIVATE_PROMPT' }, content: 'PRIVATE_PROMPT' },
      { event: '<img onerror=alert(1)>', details: { durationMS: 14, prompt: 'PRIVATE_PROMPT' } },
    ],
    tools: [{
      toolCallID: '22222222-2222-4222-8222-222222222222',
      diagnosis: { verdict: 'operation_completed_unverified', explanation: 'PRIVATE_PROMPT' },
      coverage: { appObserved: true, backendObserved: true },
      appEvents: [{ event: 'toolCompleted', details: { durationMS: 9, rawText: 'PRIVATE_PROMPT' } }],
      backendEvents: [
        { event: 'native_end', outcome: 'completed', rawScreenshot: 'PRIVATE_PROMPT' },
        { event: 'execution_end', outcome: 'failed',
          failureOrigin: { kind: 'js_rejection', stage: 'settle' },
          rawScreenshot: 'PRIVATE_PROMPT' },
      ],
    }],
    incompleteReasons: ['backend_capture_or_selection_incomplete'],
    appCapture: { launchID: '33333333-3333-4333-8333-333333333333' },
  };
  const detail = normalizeDetail(fixed, fixture, true, 'saved-run/timeline.json');
  assert.equal(detail.independentEffect, true);
  assert.equal(detail.tools[0]?.verdict, 'operation_completed_unverified');
  assert.equal(detail.tools[0]?.explanation.includes('PRIVATE_PROMPT'), false);
  assert.ok(!JSON.stringify(detail).includes('PRIVATE_PROMPT'));
  assert.ok(!JSON.stringify(detail).includes('<img'));
  assert.equal(detail.stages.find(x => x.id === 'native')?.observed, true);
  assert.deepEqual(detail.reasons, ['backend_capture_or_selection_incomplete']);
  assert.deepEqual(detail.tools[0]?.events.find(x => x.name === 'execution_end')?.failureOrigin,
    { kind: 'js_rejection', stage: 'settle' });
});

test('viewer only projects bounded failure-origin categories from backend metadata', () => {
  const row = internal.eventProjection({
    event: 'execution_end', outcome: 'failed',
    failureOrigin: { kind: 'js_rejection', stage: 'settle' },
    source: 'PRIVATE_PROMPT', error: 'PRIVATE_PROMPT',
  }, 'CUA');
  assert.deepEqual(row?.failureOrigin, { kind: 'js_rejection', stage: 'settle' });
  assert.equal(JSON.stringify(row).includes('PRIVATE_PROMPT'), false);
  const forged = internal.eventProjection({
    event: 'execution_end', failureOrigin: { kind: 'PRIVATE_PROMPT', stage: 'settle' },
  }, 'CUA');
  assert.equal(forged?.failureOrigin, null);
});

test('independent effect and tool completion are separate facts', () => {
  const result = { verdict: 'passed', expected: { aClicks: 2, bClicks: 0 }, observed: { aClicks: 1, bClicks: 0 } };
  assert.equal(verifiedFixture(result, null), false);
  assert.equal(verifiedFixture({ ...result, observed: { aClicks: 2, bClicks: 0 } }, null), true);
  const screenshot = { ...result, observed: { aClicks: 2, bClicks: 0 },
    interactionID: fixed.interactionId, verdict: 'screenshot_receipt_missing' };
  assert.equal(verifiedFixture(screenshot, null), false);
  assert.equal(verifiedFixture(screenshot, { verdict: 'passed_after_audit', originalVerdict: screenshot.verdict,
    interactionID: fixed.interactionId, evidenceCaptureComplete: true }), true);
});

test('path containment and nofollow reject symlinks and traversal', async t => {
  const root = await mkdtemp(join(tmpdir(), 'p4-read-tests-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  await writeFile(join(root, 'status.json'), JSON.stringify({ health: {} }));
  await symlink(join(root, 'status.json'), join(root, 'linked.json'));
  assert.match(await internal.boundedRead(root, ['status.json']), /health/);
  await assert.rejects(internal.boundedRead(root, ['linked.json']));
  await assert.rejects(internal.boundedRead(root, ['..', 'secret.txt']));
  await assert.rejects(internal.boundedRead(root, ['status.json/../../etc/passwd']));
  const nested = join(root, 'nested');
  await mkdir(nested);
  await symlink(root, join(nested, 'escape'));
  await assert.rejects(internal.boundedRead(root, ['nested', 'escape', 'status.json']));
});

test('no evidence directories mean unavailable metrics, never made-up successes', async t => {
  const root = await mkdtemp(join(tmpdir(), 'p4-empty-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const paths = { evidence: root, app: root, backend: root, timelineScript: '/dev/null' };
  const summary = await overview(paths);
  assert.equal(summary.summary, null);
  assert.equal(summary.traces.length, 0);
  assert.equal(summary.health.available, false);
  assert.equal(await traceDetail('repeat-1', paths), null);
  assert.equal(await traceDetail('../../private', paths), null);
});

test('live diagnostics stay unverified without an independent fixture oracle', async t => {
  const root = await mkdtemp(join(tmpdir(), 'p4-live-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const launch = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const interaction = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  const data = [
    { event: 'interactionStarted', timestamp: '2026-11-04T10:00:00Z',
      context: { interactionID: interaction }, sequence: 1, details: { capturedPrompt: 'SECRET-NEVER-EXPOSE' } },
    { event: 'runCompleted', timestamp: '2026-11-04T10:00:10Z',
      context: { interactionID: interaction }, sequence: 2, details: { capturedPrompt: 'SECRET-NEVER-EXPOSE' } },
  ].map(x => JSON.stringify(x)).join('\n') + '\n';
  await writeFile(join(root, `events-${launch}-00001.jsonl`), data);
  const paths = { evidence: root, app: root, backend: root, timelineScript: '/dev/null' };
  const summary = await overview(paths);
  assert.equal(summary.traces.length, 1);
  assert.equal(summary.traces[0].outcome, 'unverified');
  assert.equal(summary.traces[0].coverage, 'missing');
  assert.ok(!JSON.stringify(summary).includes('SECRET-NEVER-EXPOSE'));
});

test('an old partial live journal is not misrepresented as an active interaction', async t => {
  const root = await mkdtemp(join(tmpdir(), 'p4-stale-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const launch = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  const interaction = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
  await writeFile(join(root, `events-${launch}-00001.jsonl`), JSON.stringify({
    event: 'interactionStarted', timestamp: '2026-01-01T00:00:00Z',
    context: { interactionID: interaction }, sequence: 1,
  }) + '\n');
  const data = await overview({ evidence: root, app: root, backend: root, timelineScript: '/dev/null' });
  assert.equal(data.traces.length, 1);
  assert.equal(data.traces[0].outcome, 'unknown');
  assert.match(data.traces[0].summary, /No terminal event/);
});

test('live activity observes pending tool, completion, and failed calls without reading payloads', () => {
  const id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const ts = new Date().toISOString();
  const events: Record<string, unknown>[] = [
    { event: 'interactionStarted', sequence: 1, timestamp: ts, context: {} },
    { event: 'codexWorking', sequence: 2, timestamp: ts, context: {} },
    { event: 'toolReceived', sequence: 3, timestamp: ts, context: { toolCallID: id }, details: { prompt: 'SECRET' } },
  ];
  const pending = liveActivity(events);
  assert.equal(pending.phase, 'Computer Use call in progress');
  assert.equal(pending.activeToolId, id);
  assert.equal(pending.toolCalls, 1);
  assert.equal(pending.terminal, false);
  events.push({ event: 'toolFailed', sequence: 4, timestamp: ts, context: { toolCallID: id }, details: { prompt: 'SECRET' } });
  events.push({ event: 'runCompleted', sequence: 5, timestamp: ts, context: {}, details: { prompt: 'SECRET' } });
  const final = liveActivity(events);
  assert.equal(final.phase, 'Agent completed');
  assert.equal(final.failedTools, 1);
  assert.equal(final.completedTools, 0);
  assert.equal(final.activeToolId, null);
  events.push({ event: 'agentPhase', sequence: 6, timestamp: ts, context: {}, details: { phase: 'interrupted' } });
  const after = liveActivity(events);
  assert.equal(after.phase, 'Agent completed', 'late phase changes must not rewrite a completed interaction');
  assert.equal(after.latestEvent, 'runCompleted');
});

test('heavy playback does not conceal later live tool and terminal events', async t => {
  const root = await mkdtemp(join(tmpdir(), 'p4-noisy-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  const launch = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
  const interaction = 'ffffffff-ffff-4fff-8fff-ffffffffffff';
  const stamp = new Date().toISOString();
  let seq = 1;
  const rows: Record<string,unknown>[] = [{ event: 'interactionStarted', timestamp: stamp,
    context: { interactionID: interaction }, sequence: seq++ }];
  for (let i=0;i<550;i++) rows.push({ event: 'playbackBufferDrained', timestamp: stamp,
    context: { interactionID: interaction }, sequence: seq++, details: { capturedPrompt: 'SECRET' } });
  for (let i=0;i<12;i++) {
    const toolCallID = `00000000-0000-4000-8000-${String(i+1).padStart(12,'0')}`;
    rows.push({ event: 'toolReceived', timestamp: stamp, context: { interactionID: interaction, toolCallID }, sequence: seq++ });
    rows.push({ event: i<9?'toolCompleted':'toolFailed', timestamp: stamp,
      context: { interactionID: interaction, toolCallID }, sequence: seq++ });
  }
  rows.push({ event: 'runCompleted', timestamp: stamp, context: { interactionID: interaction }, sequence: seq++ });
  await writeFile(join(root, `events-${launch}-00001.jsonl`), rows.map(row=>JSON.stringify(row)).join('\n')+'\n');
  const paths = { evidence: root, app: root, backend: root, timelineScript: '/dev/null' };
  const overviewData = await overview(paths);
  assert.equal(overviewData.traces[0].toolCount, 12);
  assert.equal(overviewData.traces[0].outcome, 'unverified');
  const detail = await traceDetail(overviewData.traces[0].id, paths);
  assert.equal(detail?.liveActivity?.toolCalls, 12);
  assert.equal(detail?.liveActivity?.completedTools, 9);
  assert.equal(detail?.liveActivity?.failedTools, 3);
  assert.equal(detail?.tools.length, 12);
  assert.equal(detail?.stages.find(s=>s.id==='cua')?.observed, true);
  assert.ok(!JSON.stringify(detail).includes('SECRET'));
});

test('time to first model event is measured from acknowledgment, not total task time', () => {
  const rows: Record<string, unknown>[] = [
    { sequence: 1, timestamp: '2026-11-04T16:28:38Z', event: 'interactionStarted' },
    { sequence: 2, timestamp: '2026-11-04T16:28:52Z', event: 'turnAcknowledged' },
    { sequence: 3, timestamp: '2026-11-04T16:33:57Z', event: 'firstReasoningEvent' },
    { sequence: 4, timestamp: '2026-11-04T16:34:48Z', event: 'runCompleted' },
  ];
  const activity = liveActivity(rows);
  assert.equal(activity.modelSignalGapMs, 305_000);
  assert.equal(activity.phase, 'Agent completed');
  assert.equal(activity.lastEventAt, '2026-11-04T16:34:48Z');
});

test('harness metadata preserves failed, completed and partial runs without exposing content',async t=>{
  const root=await mkdtemp(join(tmpdir(),'oko-export-harness-'));
  t.after(()=>rm(root,{recursive:true,force:true}));
  const run='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const other='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  const command='cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  const rows=[
    {event:'turnAcknowledged'},
    {event:'harnessModelCall',details:{outcome:'completed',modelCall:{index:1,images:2,toolResults:0,
      connection:{transport:'socket'},functionCalls:1,webSearches:0,
      socketTiming:{sentMS:5,firstFrameMS:130,metadataMS:130,headers:'PRIVATE',provider:{preInferenceMS:-1,totalMS:900.5}}}}},
    {event:'harnessCommandSpawned',context:{toolCallID:command}},
    {event:'harnessCommandEnded',context:{toolCallID:command},details:{outcome:'failed',code:1}},
    {event:'harnessModelCall',details:{outcome:'failed',modelCall:{index:2,images:2,toolResults:1,connection:{transport:'http',fallback:'coolingDown'}}}},
    {event:'turnSummary',details:{outcome:'failed',code:-1009,agent:{model:'gpt-6.2-sol',effort:'low'},
      turn:{failure:'httpConnectionFailed',input:{images:1},harness:{lastStage:'model',
        images:[{source:'scene',width:2560,height:1600,detail:'auto',path:'PRIVATE'}]}}}},
    {event:'harnessModelCall',context:{runID:other},details:{outcome:'completed',modelCall:{index:1}}},
  ].map((row,i)=>({...row,context:{interactionID:fixed.interactionId,runID:run,...row.context},sequence:i,elapsedMilliseconds:i}));
  await writeFile(join(root,'events-'+run+'-00001.jsonl'),rows.map(row=>JSON.stringify(row)).join('\n'));
  const detail=await traceDetail('live-'+fixed.interactionId,{app:root,evidence:root,backend:root,timelineScript:'/none'});
  assert.ok(detail);
  assert.equal(detail.trace.toolCount,1);
  assert.equal(detail.tools[0].verdict,'app_tool_failed');
  assert.equal(detail.observability?.tools[0].outcome,'failed');
  assert.equal(detail.harnessRuns?.length,2);
  const first=detail.harnessRuns![0];
  assert.equal(first.summary?.networkCode,-1009);
  assert.equal(first.summary?.model,'gpt-6.2-sol');
  assert.equal(first.summary?.effort,'low');
  assert.deepEqual(first.calls[0].socketTiming,{sentMS:5,firstFrameMS:130,metadataMS:130,lastFrameBeforeCreatedMS:null,
    createdMS:null,provider:{preInferenceMS:null,totalMS:900.5}});
  assert.equal(first.calls[1].socketTiming,null);
  assert.equal(first.calls[1].toolResults,1);
  assert.equal(first.calls[1].startMs,null);
  assert.equal(first.summary?.images?.[0].width,2560);
  assert.equal(detail.harnessRuns![1].summary,null);
  assert.ok(!JSON.stringify(detail).includes('PRIVATE'));
});

test('a failed or cancelled harness turn keeps its terminal outcome after interaction cleanup', () => {
  for (const [outcome, phase] of [['failed','Request failed'], ['cancelled','Stopped'], ['completed','Agent completed']]) {
    const activity = liveActivity([
      {event:'turnSummary', sequence:1, details:{outcome, turn:{harness:{lastStage:'model'}}}},
      {event:'interactionCompleted', sequence:2},
    ]);
    assert.equal(activity.terminal,true);
    assert.equal(activity.phase,phase);
  }
});
