import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  callTimes, chips, lanes, median, segments, shape, stageTimes, turnEnd, usualTimes,
} from '../src/turns/model.ts';
import type { TurnRecord } from '../src/types.ts';

function makeTurn(overrides: Partial<TurnRecord> = {}): TurnRecord {
  return {
    id: '00000000-0000-4000-8000-000000000001',
    launchID: '00000000-0000-4000-8000-000000000099',
    at: '2026-11-20T10:00:00.000Z',
    source: 'mine',
    sourceReason: 'shortcut and microphone',
    build: 'build-1',
    runtime: 'harness',
    input: 'voice',
    model: 'gpt-6.2-sol',
    effort: 'medium',
    outcome: 'completed',
    kind: 'answer',
    lastStage: null,
    failure: null,
    stopped: false,
    totalMS: 2800,
    firstWordMS: 2650,
    voice: { keyUpMS: 1500, transcribedMS: 1700 },
    prep: { startMS: 1710, durationMS: 50, captureStartMS: 1712, captureMS: 240 },
    calls: [{
      index: 1, outcome: 'completed', startMS: 1760, connectMS: 40, createdMS: 260,
      firstTextMS: 890, finishedMS: 1000, transport: 'socket', reused: true, waitMS: 0,
      fallback: null, retries: 0, images: 1, imageBytes: 120_000, requestBytes: 150_000,
      inputItems: 4, toolResults: 0, functionCalls: 0, webSearches: 0,
      tokens: { input: 9000, cached: 6000, cacheWrite: 0, output: 40, reasoning: 0 },
    }],
    commands: [],
    steers: [],
    answer: { shownMS: 2650 },
    actions: [],
    speech: { startMS: 2660, firstAudioMS: 2820, endMS: 4200, end: 'completed' },
    tokens: { input: 9000, cached: 6000, cacheWrite: 0, output: 40, reasoning: 0 },
    images: 1,
    evidence: { expected: ['interactionStarted', 'turnSummary'], missing: [] },
    ...overrides,
  };
}

test('segments and lanes map a voice turn on one clock and flag gaps >= 80 ms', () => {
  const t = makeTurn();
  const segs = segments(t);
  assert.deepEqual(lanes(segs), ['Voice', 'Screen capture', 'Preparation', 'Model call 1', 'Speech']);
  assert.equal(segs.some(s => s.stage === 'you' && s.start === 0 && s.end === 1500), true);
  assert.equal(segs.some(s => s.stage === 'send' && s.start === 1800 && s.end === 2020), true);
  assert.equal(segs.some(s => s.stage === 'speechPrep' && s.overlap === true), true);
  assert.equal(segs.some(s => s.stage === 'gap'), false);
  assert.equal(turnEnd(t), 4200);

  const gappy = makeTurn({
    calls: [{ ...makeTurn().calls[0], startMS: 2100 }],
    totalMS: 3200,
  });
  const gapSeg = segments(gappy).find(s => s.stage === 'gap');
  assert.ok(gapSeg);
  assert.equal(gapSeg.start, 1760);
  assert.equal(gapSeg.end, 2100);
});

test('usualTimes and chips detect slow stages, consent waits, cache misses and missing events', () => {
  const baseline = [1, 2, 3, 4].map(n => makeTurn({ id: `00000000-0000-4000-8000-00000000000${n}` }));
  const usual = usualTimes(baseline);
  const shapeKey = 'harness/voice/answer';
  assert.equal(usual.turns[shapeKey].n, 4);
  assert.equal(usual.turns[shapeKey].send, 260);
  assert.equal(usual.calls[`${shapeKey}#1`].think, 630);
  assert.equal(median([100, 200, 300, 400]), 250);

  const slowTurn = makeTurn({
    id: '00000000-0000-4000-8000-000000000009',
    calls: [{
      ...makeTurn().calls[0],
      createdMS: 1600,
      firstTextMS: 2100,
      finishedMS: 2300,
      images: 3,
      requestBytes: 2_400_000,
      tokens: { input: 10_000, cached: 500, cacheWrite: 0, output: 50, reasoning: 0 },
    }],
    commands: [{
      id: 'cmd-1', callIndex: 1,
      consent: { askedMS: 2310, answeredMS: 4510, answer: 'allowed' },
      startMS: 4520, endMS: 4600, exitCode: 0, outcome: 'completed',
    }],
    evidence: { expected: ['interactionStarted', 'turnSummary'], missing: [{ event: 'turnSummary', cause: 'dropped' }] },
  });

  const times = stageTimes(slowTurn);
  assert.equal(times.send, 1600);
  assert.equal(callTimes(slowTurn, 1).send, 1600);

  const found = chips(slowTurn, usual);
  assert.ok(found.some(c => c.tone === 'wait' && c.text.includes('2.2 s')));
  assert.ok(found.some(c => c.tone === 'slow' && c.stage === 'send' && c.text.includes('2.4 MB')));
  assert.ok(found.some(c => c.tone === 'cost' && c.text.includes('Cache miss: 5% cached')));
  assert.ok(found.some(c => c.tone === 'cost' && c.text.includes('3 screenshots')));
  assert.ok(found.some(c => c.tone === 'evidence' && c.text === '1 event missing'));
  assert.equal(shape(slowTurn), 'Voice · 1 command');
});

test('pricing computes exact API-equivalent cost for gpt-6.2-sol and returns null for unknown models', async () => {
  const { callCost, dollars, priceFor, totalCost, turnCost } = await import('../src/turns/model.ts');
  const sol = priceFor('gpt-6.2-sol');
  assert.ok(sol);
  assert.equal(sol.input, 2.0);
  assert.equal(sol.output, 10.0);
  assert.equal(sol.cachedReadRate, 0.05);
  assert.equal(sol.cacheWriteRate, 1.25);
  assert.equal(priceFor('openai-native'), null);
  assert.equal(priceFor('gpt-99-unknown'), null);
  assert.equal(priceFor(null), null);

  // 10,000 input = 2,000 fresh + 6,000 cached + 2,000 cacheWrite; 500 output
  // fresh: 2000 * $2 / 1e6 = $0.004
  // cached: 6000 * $2 * 0.05 / 1e6 = $0.0006
  // write: 2000 * $2 * 1.25 / 1e6 = $0.005
  // output: 500 * $10 / 1e6 = $0.005
  // total = $0.0146
  const t = makeTurn({
    model: 'gpt-6.2-sol',
    calls: [{
      ...makeTurn().calls[0],
      tokens: { input: 10_000, cached: 6_000, cacheWrite: 2_000, output: 500, reasoning: 100 },
    }],
  });
  const c1 = callCost(t.calls[0], 'gpt-6.2-sol');
  assert.ok(c1 !== null && Math.abs(c1 - 0.0146) < 1e-9);
  const tc = turnCost(t);
  assert.equal(tc.partial, false);
  assert.ok(tc.dollars !== null && Math.abs(tc.dollars - 0.0146) < 1e-9);
  assert.equal(dollars(tc.dollars), '$0.01');
  assert.equal(dollars(0.0046), '$0.0046');
  assert.equal(dollars(null), '—');

  // Unknown model must yield null cost, never 0
  const unknown = makeTurn({ model: 'openai-native' });
  assert.deepEqual(turnCost(unknown), { dollars: null, partial: false });

  // Partial turn (call 2 missing tokens) marks partial: true
  const partial = makeTurn({
    model: 'gpt-6.2-sol',
    calls: [t.calls[0], { ...t.calls[0], index: 2, tokens: null }],
  });
  const pc = turnCost(partial);
  assert.equal(pc.partial, true);
  assert.ok(pc.dollars !== null && Math.abs(pc.dollars - 0.0146) < 1e-9);

  // Total cost across mixed known and unknown turns
  const agg = totalCost([t, unknown, partial]);
  assert.equal(agg.knownTurns, 2);
  assert.equal(agg.partialTurns, 1);
  assert.equal(agg.unknownTurns, 1);
  assert.ok(agg.dollars !== null && Math.abs(agg.dollars - 0.0292) < 1e-9);
  assert.deepEqual(totalCost([unknown]), { dollars: null, knownTurns: 0, partialTurns: 0, unknownTurns: 1 });
});

test('slice 5 timeline splits upload/accept, web search intervals, write/finish, and cancelReason chip', () => {
  const t = makeTurn({
    outcome: 'cancelled',
    stopped: false,
    cancelReason: 'newTurn',
    calls: [{
      ...makeTurn().calls[0],
      connectMS: 20, sentMS: 100, createdMS: 260,
      firstTextMS: 700, lastTextMS: 920, finishedMS: 1000,
      webSearches: 1,
      webSearchIntervals: [{ startedMS: 320, finishedMS: 580 }],
    }],
  });
  const segs = segments(t).filter(s => s.call === 1);
  assert.deepEqual(segs.map(s => s.stage), ['connect', 'upload', 'accept', 'think', 'search', 'think', 'write', 'finish']);
  const foundChips = chips(t, { turns: {}, calls: {} });
  assert.ok(foundChips.some(c => c.text === 'Replaced by new turn'));
});

test('slice 6 overview summary, time-by-kind, spend, daily trend, and build markers', async () => {
  const {
    buildMarkers, latestBuild, niceTicks, overviewDaily, overviewSpend, overviewSummary, overviewTimeByKind, p90,
  } = await import('../src/turns/model.ts');

  assert.equal(p90([100, 200, 300, 400, 500, 600, 700, 800, 900, 1000]), 900);
  assert.equal(p90([]), null);

  const turns: TurnRecord[] = [
    makeTurn({
      id: 't1', at: '2026-11-19T10:00:00.000Z', build: 'build-aaa-111',
      firstWordMS: 1000, totalMS: 2000, kind: 'answer',
      calls: [{
        ...makeTurn().calls[0],
        composition: { instructionsBytes: 10_000, historyTextBytes: 5_000, screenshotBytes: 120_000, commandOutputBytes: 0 },
      }],
    }),
    makeTurn({
      id: 't2', at: '2026-11-20T11:00:00.000Z', build: 'build-bbb-222',
      firstWordMS: 3000, totalMS: 5000, kind: 'command',
      commands: [{
        id: 'c1', callIndex: 1,
        consent: { askedMS: 2700, answeredMS: 4700, answer: 'allowed' },
        startMS: 4700, endMS: 4950, exitCode: 0, outcome: 'completed', outputBytes: 24_000,
      }],
      calls: [{
        ...makeTurn().calls[0],
        requestBytes: 180_000, imageBytes: 100_000, composition: null,
      }],
    }),
    makeTurn({
      id: 't3', at: '2026-11-20T12:00:00.000Z', build: 'build-bbb-222',
      outcome: 'failed', failure: 'networkError', model: 'openai-native',
      tokens: null, calls: [{ ...makeTurn().calls[0], tokens: null }],
      evidence: { expected: ['turnSummary'], missing: [{ event: 'turnSummary', cause: 'dropped' }] },
    }),
  ];

  const sum = overviewSummary(turns);
  assert.equal(sum.turns, 3);
  assert.equal(sum.completed, 2);
  assert.equal(sum.failed, 1);
  assert.equal(sum.missing, 1);
  assert.equal(sum.firstWord, 2000);
  assert.equal(sum.firstWord90, 3000);
  assert.equal(sum.total, 3500);
  assert.equal(sum.cost.knownTurns, 2);
  assert.equal(sum.cost.unknownTurns, 1);
  assert.ok(sum.cachedShare != null && Math.abs(sum.cachedShare - (12_000 / 18_000)) < 1e-9);

  const byKind = overviewTimeByKind(turns);
  assert.deepEqual(byKind.map(r => r.kind), ['answer', 'command']);
  assert.ok(byKind[1].parts.some(p => p.key === 'consent' && p.ms === 2000));
  assert.ok(byKind[1].parts.some(p => p.key === 'run' && p.ms === 250));

  const spend = overviewSpend(turns);
  assert.equal(spend.pricedCalls, 2);
  assert.equal(spend.unpricedCalls, 1);
  assert.equal(spend.compositionCalls, 1);
  assert.equal(spend.fallbackCalls, 2);
  assert.equal(spend.made.instructions, 10_000);
  assert.equal(spend.made.history, 5_000);
  assert.equal(spend.made.screenshots, 340_000);
  assert.equal(spend.made.other, 110_000);
  assert.ok(spend.money.fresh > 0 && spend.money.cached > 0 && spend.money.output > 0);

  const days = overviewDaily(turns);
  assert.equal(days.length, 2);
  assert.equal(days[0].day, '2026-11-19');
  assert.equal(days[1].day, '2026-11-20');
  assert.equal(days[1].n, 2);

  const markers = buildMarkers(turns);
  assert.equal(markers.length, 1);
  assert.equal(markers[0].build, 'build-bbb-222');
  assert.equal(markers[0].label, 'build-bb');

  const latest = latestBuild(turns, 'build-bbb-222');
  assert.equal(latest?.build, 'build-bbb-222');
  assert.equal(latest?.at, Date.parse('2026-11-20T11:00:00.000Z'));

  const ticks = niceTicks(13.2, 5);
  assert.equal(ticks.list[0], 0);
  assert.ok(ticks.top >= 13.2);
});

test('slice 7 liveTurnState and findRunningTurn track active stages and elapsed time', async () => {
  const { findRunningTurn, liveTurnState } = await import('../src/turns/model.ts');

  const now = Date.parse('2026-11-21T03:00:10.000Z');
  const baseRunning = makeTurn({
    id: 'run-1',
    at: '2026-11-21T03:00:00.000Z',
    outcome: 'running',
    totalMS: null,
    firstWordMS: null,
    answer: null,
    speech: null,
    calls: [{
      ...makeTurn().calls[0],
      index: 1, connectMS: 30, sentMS: 90, createdMS: 240, firstTextMS: null, finishedMS: null,
      webSearchIntervals: [{ startedMS: 300, finishedMS: null }],
    }],
    commands: [],
  });

  const searching = liveTurnState(baseRunning, now);
  assert.equal(searching.stage, 'Searching the web');
  assert.equal(searching.step, 'Model call 1');
  assert.equal(searching.elapsedMS, 10_000);

  const consentTurn = makeTurn({
    ...baseRunning,
    id: 'run-2',
    at: '2026-11-21T03:00:05.000Z',
    calls: [{ ...makeTurn().calls[0], index: 1, finishedMS: 1000 }],
    commands: [{
      id: 'cmd-live', callIndex: 1,
      consent: { askedMS: 1100, answeredMS: null, answer: null },
      startMS: null, endMS: null, exitCode: null, outcome: null,
    }],
  });
  const waiting = liveTurnState(consentTurn, now);
  assert.equal(waiting.stage, 'Waiting for your consent');
  assert.equal(waiting.step, 'Command 1');
  assert.equal(waiting.elapsedMS, 5_000);

  const writing = liveTurnState(makeTurn({
    ...baseRunning,
    calls: [{ ...makeTurn().calls[0], index: 2, firstTextMS: 900, finishedMS: null, webSearchIntervals: null }],
  }), now);
  assert.equal(writing.stage, 'Writing the answer');
  assert.equal(writing.step, 'Model call 2');

  const doneTurn = makeTurn({ id: 'done-1', outcome: 'completed' });
  const testRunning = makeTurn({ ...baseRunning, id: 'run-test', source: 'test', at: '2026-11-21T03:00:09.000Z' });
  assert.equal(findRunningTurn([doneTurn, baseRunning, consentTurn, testRunning], 'mine')?.id, 'run-2');
  assert.equal(findRunningTurn([doneTurn, testRunning], 'mine'), null);
});

test('slice 8 availableBuilds and compareCohorts compute build cohorts and signed deltas', async () => {
  const { availableBuilds, compareCohorts } = await import('../src/turns/model.ts');

  const oldTurns = [
    makeTurn({ id: 'o1', build: 'build-old-111', at: '2026-11-12T10:00:00.000Z', firstWordMS: 3000, totalMS: 5000, calls: [{ ...makeTurn().calls[0], createdMS: 400, firstTextMS: 1200, finishedMS: 1500, tokens: { input: 10_000, cached: 4000, cacheWrite: 0, output: 80, reasoning: 0 } }], tokens: { input: 10_000, cached: 4000, cacheWrite: 0, output: 80, reasoning: 0 } }),
    makeTurn({ id: 'o2', build: 'build-old-111', at: '2026-11-13T10:00:00.000Z', firstWordMS: 3200, totalMS: 5200, outcome: 'failed', failure: 'timeout' }),
  ];
  const newTurns = [
    makeTurn({ id: 'n1', build: 'build-new-222', at: '2026-11-20T10:00:00.000Z', firstWordMS: 1800, totalMS: 3000, calls: [{ ...makeTurn().calls[0], createdMS: 200, firstTextMS: 700, finishedMS: 900, tokens: { input: 10_000, cached: 8000, cacheWrite: 0, output: 40, reasoning: 0 } }], tokens: { input: 10_000, cached: 8000, cacheWrite: 0, output: 40, reasoning: 0 } }),
    makeTurn({ id: 'n2', build: 'build-new-222', at: '2026-11-21T10:00:00.000Z', firstWordMS: 2000, totalMS: 3200, calls: [{ ...makeTurn().calls[0], createdMS: 200, firstTextMS: 800, finishedMS: 1000, tokens: { input: 10_000, cached: 8000, cacheWrite: 0, output: 40, reasoning: 0 } }], tokens: { input: 10_000, cached: 8000, cacheWrite: 0, output: 40, reasoning: 0 } }),
  ];

  const builds = availableBuilds([...oldTurns, ...newTurns]);
  assert.deepEqual(builds.map(b => b.build), ['build-new-222', 'build-old-111']);
  assert.equal(builds[0].n, 2);
  assert.equal(builds[0].completed, 2);
  assert.equal(builds[1].completed, 1);

  const cmp = compareCohorts(oldTurns, newTurns);
  assert.equal(cmp.firstWord.base, 3000);
  assert.equal(cmp.firstWord.next, 1900);
  assert.equal(cmp.firstWord.diff, -1100);
  assert.equal(cmp.firstWord.tone, 'ok');
  assert.equal(cmp.completionRate.tone, 'ok');
  assert.equal(cmp.costPerTurn.tone, 'ok');
  assert.equal(cmp.cachedShare.tone, 'ok');
  const sendStage = cmp.stages.find(s => s.key === 'send');
  assert.ok(sendStage && sendStage.base === 400 && sendStage.next === 200 && sendStage.delta.tone === 'ok');
  assert.equal(cmp.byKind.length, 1);
  assert.equal(cmp.byKind[0].kind, 'answer');
});



