import assert from 'node:assert/strict';
import { test } from 'node:test';
import { appendFile, mkdir, rm, symlink, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { spawn } from 'node:child_process';
import { readJournal } from '../server/journal.ts';
import { launchSource, projectTurns, summaryOf } from '../server/turns.ts';
import { buildReport, formatReport } from '../server/report.ts';
import { LIST_LIMIT, questionList, readTurnText, turnText } from '../server/turn-text.ts';
import { turnCost } from '../src/turns/model.ts';
import {
  BASE, Launch, failed, id, modelCall, speak, stopped, summary, tempRoot, threeCalls, type, typedCommand,
  typedSearch, voiceAnswer, writeStatus,
} from './journal-fixture.ts';

const HOUR = 3_600_000;
const turn = (n: number, at: number) => ({ interaction: id(n), run: id(500 + n), at });

/** One launch of real use with every kind of turn and three of the four gap causes. */
function useLaunch(): Launch {
  const l = new Launch(id(1));
  l.add(0, 'captureStarted', {}, { outcome: 'started' }).add(5, 'harnessRuntimeSelected');
  voiceAnswer(l, turn(11, 10_000), id(801));
  typedCommand(l, turn(12, 30_000), id(701));
  typedSearch(l, turn(13, 50_000));
  threeCalls(l, turn(14, 70_000));
  // A question asked while turn 14 runs: Oko sends it as steering, not as a new run.
  l.add(71_000, 'interactionStarted', { interactionID: id(21) })
    .add(71_001, 'submissionAccepted', { interactionID: id(21) }, { outcome: 'started', queueCount: 0 });
  stopped(l, turn(15, 90_000));
  failed(l, turn(16, 110_000));
  // Key held, nothing said: never reaches the agent.
  l.add(130_000, 'interactionStarted', { interactionID: id(22) })
    .add(130_000, 'shortcutPressed', { interactionID: id(22) })
    .add(130_100, 'microphoneEngineStarting', { interactionID: id(22) })
    .add(130_900, 'transcriptionNoSpeech', { interactionID: id(22) });
  // notRecorded: call 2 of 3 is missing.
  threeCalls(l, turn(17, 150_000), 2);
  // dropped: records were numbered and lost, and the summary is among them.
  const t8 = turn(18, 170_000), r8 = { interactionID: t8.interaction, runID: t8.run };
  const run8 = type(l, t8) + 1;
  l.add(run8, 'runStarted', r8, { outcome: 'started' }).lose(2);
  modelCall(l, t8, run8 + 1050, 1, 50);
  l.add(run8 + 1000, 'firstTimelineAnswerPublished', r8)
    .add(run8 + 1100, 'runCompleted', r8, { outcome: 'completed' })
    .add(run8 + 1100, 'interactionCompleted', { interactionID: t8.interaction });
  // quit: the launch's last turn never finished and the launch fell silent.
  const t9 = turn(19, 190_000), r9 = { interactionID: t9.interaction, runID: t9.run };
  l.add(type(l, t9) + 1, 'runStarted', r9, { outcome: 'started' });
  return l;
}

async function useJournal(t: { after: (fn: () => Promise<void>) => void }) {
  const root = await tempRoot();
  t.after(() => rm(root, { recursive: true, force: true }));
  await useLaunch().write(root, 40);
  await writeStatus(root, id(99));
  await writeText(root);
  return root;
}

/** Captured text for two turns, as Oko keeps it for 24 hours. */
async function writeText(root: string) {
  const session = join(root, 'sessions', id(600).toUpperCase());
  await mkdir(session, { recursive: true });
  const row = (kind: string, n: number, text: string, second: number) => JSON.stringify({
    kind, text, timestamp: new Date(BASE + second * 1000).toISOString(), context: { interactionID: id(n).toUpperCase() } });
  await writeFile(join(session, 'text.jsonl'), [
    row('transcript', 11, 'SECRET partial', 11), row('transcript', 11, 'SECRET spoken question', 12),
    row('agentFinal', 11, 'SECRET answer', 13),
    row('prompt', 12, 'SECRET typed   question\n' + 'x'.repeat(400), 30), row('transcript', 12, 'not the question', 31),
    row('agentFinal', 12, 'first draft', 34), row('agentFinal', 12, 'SECRET final answer', 35),
    '{"kind":"prompt","text":"no interaction"}', 'not json',
  ].join('\n') + '\n');
}

test('each kind of turn is projected on one clock from key-down', async t => {
  const root = await useJournal(t);
  const { turns, unsent } = projectTurns(await readJournal(root), BASE + HOUR);
  const byId = new Map(turns.map(item => [item.id, item]));

  const voice = byId.get(id(11))!;
  assert.equal(voice.source, 'mine');
  assert.equal(voice.runtime, 'harness');
  assert.equal(voice.input, 'voice');
  assert.equal(voice.kind, 'answer');
  assert.equal(voice.outcome, 'completed');
  assert.equal(voice.model, 'gpt-6.2-sol');
  assert.equal(voice.effort, 'low');
  assert.deepEqual(turnCost(voice), { dollars: 0.0107, partial: false });
  assert.deepEqual(voice.voice, { keyUpMS: 1500, transcribedMS: 1700 });
  // Run start = turnSummary time − its duration = 1710 ms after key-down.
  assert.deepEqual(voice.prep, { startMS: 1710, durationMS: 50, captureStartMS: 1712, captureMS: 240,
    imageEncodeMS: null, encodedImageBytes: null, requestBuildMS: null });
  assert.equal(voice.calls[0].startMS, 1760);
  assert.equal(voice.calls[0].finishedMS, 1000);
  assert.equal(voice.firstWordMS, 2670);
  assert.equal(voice.totalMS, 2772);
  assert.deepEqual(voice.speech, { startMS: 1711, firstAudioMS: 2810, endMS: 5710, end: 'completed' });
  assert.deepEqual(voice.tokens, { input: 9000, cached: 4000, cacheWrite: 0, output: 30, reasoning: 0 });
  assert.deepEqual(voice.evidence.missing, []);

  const command = byId.get(id(12))!;
  assert.equal(command.input, 'typed');
  assert.equal(command.kind, 'command');
  assert.deepEqual(command.commands, [{ id: id(701), callIndex: 1,
    consent: { askedMS: 1062, answeredMS: 3062, answer: 'allowed' },
    startMS: 3072, endMS: 3112, exitCode: 0, outcome: 'completed', outputBytes: null, outputTruncated: null }]);
  assert.deepEqual(command.calls.map(call => call.startMS), [52, 3122]);
  assert.deepEqual(command.actions, [{ kind: 'open', atMS: 4212, endMS: 4292, ok: true, app: 'com.apple.Preview' }]);
  assert.deepEqual(command.evidence.missing, []);

  assert.equal(byId.get(id(13))!.kind, 'search');
  assert.equal(byId.get(id(13))!.calls[0].webSearches, 2);

  const three = byId.get(id(14))!;
  assert.deepEqual(three.calls.map(call => call.index), [1, 2, 3]);
  assert.deepEqual(three.steers, [{ id: id(21), atMS: 1001, outcome: null }], 'when it was accepted');
  assert.equal(byId.has(id(21)), false, 'a steer is not a turn of its own');

  const stop = byId.get(id(15))!;
  assert.equal(stop.outcome, 'cancelled');
  assert.equal(stop.stopped, true);
  assert.equal(stop.lastStage, 'model');
  assert.deepEqual(stop.evidence.missing, []);

  const fail = byId.get(id(16))!;
  assert.equal(fail.outcome, 'failed');
  assert.equal(fail.failure, 'rateLimitExceeded');
  assert.deepEqual(fail.evidence.missing, []);

  assert.deepEqual(unsent.map(item => [item.id, item.reason]), [[id(22), 'transcriptionNoSpeech']]);
  assert.deepEqual(turns.map(item => item.id), [19, 18, 17, 16, 15, 14, 13, 12, 11].map(id), 'newest first');
});

test('a missing event names its likeliest cause', async t => {
  const root = await useJournal(t);
  const { turns } = projectTurns(await readJournal(root), BASE + HOUR);
  const missing = (n: number) => turns.find(item => item.id === id(n))!.evidence.missing;
  assert.deepEqual(missing(17), [{ event: 'harnessModelCall 2', cause: 'notRecorded' }]);
  assert.deepEqual(missing(18), [{ event: 'turnSummary', cause: 'dropped' }]);
  assert.deepEqual(missing(19), [
    { event: 'turnSummary', cause: 'quit' }, { event: 'runCompleted or runEnded', cause: 'quit' }]);
  assert.equal(turns.find(item => item.id === id(19))!.outcome, 'unknown');
});

test('a turn cut by retention blames retention for its lost start', async t => {
  const root = await tempRoot();
  t.after(() => rm(root, { recursive: true, force: true }));
  const l = new Launch(id(2));
  voiceAnswer(l, turn(31, 1_000));
  voiceAnswer(l, turn(32, 20_000));
  await l.write(root, 4, 1); // segment 0 (the first four records) is gone
  const journal = await readJournal(root);
  assert.equal(journal.launches[0].removedBefore, 5);
  const { turns } = projectTurns(journal, BASE + HOUR);
  const cut = turns.find(item => item.id === id(31))!;
  assert.deepEqual(cut.evidence.missing, [{ event: 'interactionStarted', cause: 'retention' }]);
  assert.deepEqual(turns.find(item => item.id === id(32))!.evidence.missing, []);
});

test('writer health above zero makes a gap in the current launch a drop', async t => {
  const root = await tempRoot();
  t.after(() => rm(root, { recursive: true, force: true }));
  const l = new Launch(id(3));
  voiceAnswer(l, turn(41, 1_000));
  const t2 = turn(42, 20_000), r = { interactionID: t2.interaction, runID: t2.run };
  const run = type(l, t2) + 1;
  l.add(run, 'runStarted', r, { outcome: 'started' });
  modelCall(l, t2, run + 1050, 1, 50);
  summary(l, t2, run + 1060, run, 'completed');
  l.add(run + 1061, 'runCompleted', r, { outcome: 'completed' })
    .add(run + 1061, 'interactionCompleted', { interactionID: t2.interaction });
  await l.write(root);
  await writeStatus(root, id(3), { droppedRecords: 2 });
  const { turns } = projectTurns(await readJournal(root), BASE + HOUR);
  const turn42 = turns.find(item => item.id === id(42))!;
  assert.deepEqual(turn42.evidence.missing, [{ event: 'firstTimelineAnswerPublished', cause: 'dropped' }]);
  assert.equal(turn42.build, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee', 'the current launch knows its build');
});

test('an unfinished turn in a live launch is running, not missing events', async t => {
  const root = await tempRoot();
  t.after(() => rm(root, { recursive: true, force: true }));
  const l = new Launch(id(4));
  voiceAnswer(l, turn(51, 1_000));
  const t2 = turn(52, 20_000);
  l.add(speak(l, t2) + 5, 'runStarted', { interactionID: t2.interaction, runID: t2.run }, { outcome: 'started' });
  await l.write(root);
  await writeStatus(root, id(4));
  const { turns, unsent } = projectTurns(await readJournal(root), BASE + 30_000);
  const live = turns.find(item => item.id === id(52))!;
  assert.equal(live.outcome, 'running');
  assert.equal(live.totalMS, null);
  assert.deepEqual(live.evidence.missing, []);
  assert.deepEqual(unsent, []);
});

test('launches are told apart: your use, scripted presses, the test host', async t => {
  const scripted = new Launch(id(5));
  scripted.add(0, 'interactionStarted', { interactionID: id(61) }).add(1, 'shortcutPressed', { interactionID: id(61) });
  const host = new Launch(id(6));
  typedSearch(host, turn(62, 1_000));
  const fixture = new Launch(id(7));
  fixture.add(0, 'composerInsert', {}, { composerInsert: { bundleID: 'fixture.app' } });
  const root = await tempRoot();
  t.after(() => rm(root, { recursive: true, force: true }));
  for (const l of [useLaunch(), scripted, host, fixture]) await l.write(root);
  const journal = await readJournal(root);
  assert.deepEqual(journal.launches.map(launch => launchSource(launch).source).sort(), ['mine', 'test', 'test', 'test']);
  const { turns } = projectTurns(journal, BASE + HOUR);
  assert.equal(turns.find(item => item.id === id(62))!.source, 'test');
});

test('the index reads every launch, caches unchanged files and sees appends', async t => {
  const root = await tempRoot();
  t.after(() => rm(root, { recursive: true, force: true }));
  for (let n = 0; n < 8; n++) {
    const l = new Launch(id(100 + n));
    typedSearch(l, turn(200 + n, 1_000));
    await l.write(root);
  }
  // A half-written last line is ignored; a symbolic link is never followed.
  await appendFile(join(root, `events-${id(100).toUpperCase()}-00000.jsonl`), '{"event":"runSt');
  await writeFile(join(root, 'elsewhere.jsonl'), JSON.stringify({ event: 'interactionStarted', sequence: 1 }) + '\n');
  await symlink(join(root, 'elsewhere.jsonl'), join(root, `events-${id(199).toUpperCase()}-00000.jsonl`));
  const first = await readJournal(root);
  assert.equal(first.launches.length, 8, 'no five-file cap; the link is skipped');
  assert.equal(first.malformed, 0);
  assert.equal(projectTurns(first, BASE + HOUR).turns.length, 8);
  const again = await readJournal(root);
  assert.equal(again.launches[0].rows[0], first.launches[0].rows[0], 'unchanged files are not parsed again');
  await appendFile(join(root, `events-${id(100).toUpperCase()}-00000.jsonl`),
    'arted"}\n' + JSON.stringify({ event: 'agentPhase', sequence: 99, elapsedMilliseconds: 9_000 }) + '\n');
  const appended = await readJournal(root);
  const launch = appended.launches.find(item => item.id === id(100))!;
  assert.equal(launch.rows.at(-1)!.event, 'agentPhase');
  assert.deepEqual(launch.gaps, [{ after: 8, before: 99 }], 'a skipped sequence is a gap');
});

test('projected turns and the report carry no captured text', async t => {
  const root = await useJournal(t);
  const journal = await readJournal(root);
  const projection = projectTurns(journal, BASE + HOUR);
  assert.ok(!JSON.stringify(projection).includes('SECRET'));
  assert.equal('events' in summaryOf(projection.turns[0]), false);
  const report = buildReport(journal, projection, BASE + HOUR);
  const text = formatReport(report);
  assert.ok(!text.includes('SECRET'));
  const mine = report.turns.find(row => row.source === 'mine')!;
  assert.equal(mine.total, 9);
  assert.equal(mine.withGaps, 3);
  assert.equal(report.steers, 1);
  assert.deepEqual(report.gaps.map(gap => `${gap.event}/${gap.cause}/${gap.mine}`).sort(), [
    'harnessModelCall 2/notRecorded/1', 'runCompleted or runEnded/quit/1', 'turnSummary/dropped/1', 'turnSummary/quit/1']);
  assert.equal(report.journal.lostRecords, 2);
  assert.ok(report.daysThatFit! > 100, 'a tiny journal fits the budget for months');
  assert.match(text, /## Missing events/);
});

test('captured text: the first prompt or last transcript, and the last answer', async t => {
  const root = await useJournal(t);
  const all = await readTurnText(root);
  assert.deepEqual(all.get(id(11)), { question: 'SECRET spoken question', answer: 'SECRET answer', steps: [], searchQueries: [], commands: [], okoBlocks: [] });
  assert.equal(all.get(id(12))?.answer, 'SECRET final answer');
  assert.ok(all.get(id(12))?.question?.startsWith('SECRET typed'));
  assert.equal(all.size, 2);
  const list = questionList(all);
  assert.equal(list[id(12)].length, LIST_LIMIT);
  assert.ok(list[id(12)].startsWith('SECRET typed question x'), 'whitespace collapsed');
  assert.deepEqual(turnText(all, id(13)), { id: id(13), question: null, questionTruncated: false, answer: null, answerTruncated: false, steps: [], searchQueries: [], commands: [], okoBlocks: [] });
});

test('slice 5 fields project launchKind, build, call splits, composition, web searches, command sizes, steers and extended text', async t => {
  const root = await tempRoot();
  t.after(() => rm(root, { recursive: true, force: true }));
  const l = new Launch(id(90));
  const t1 = turn(91, 1_000), r1 = { interactionID: t1.interaction, runID: t1.run }, subSteer = id(92), cmdID = id(791);
  l.add(0, 'captureStarted', {}, { outcome: 'started', launchKind: 'app', build: { version: '1.0', bundleID: 'dev.oko', imageUUID: '11111111-2222-4333-8444-555555555555', osVersion: 'macOS' } });
  l.add(10, 'harnessRuntimeSelected');
  l.add(t1.at, 'interactionStarted', { interactionID: t1.interaction })
    .add(t1.at + 1, 'submissionAccepted', { interactionID: t1.interaction }, { outcome: 'started' })
    .add(t1.at + 2, 'runStarted', r1, { outcome: 'started' })
    .add(t1.at + 1000, 'harnessModelCall', r1, {
      outcome: 'completed', durationMS: 900,
      modelCall: {
        index: 1, startedAtTurnMS: 100, requestBytes: 120_000, inputItems: 3, images: 1, imageBytes: 80_000,
        connectedMS: 10, sentMS: 90, createdMS: 200, firstTextMS: 600, lastTextMS: 850, finishedMS: 900,
        connection: { transport: 'socket', reused: true },
        socketTiming: { sentMS: 89, firstFrameMS: 120, metadataMS: 120, lastFrameBeforeCreatedMS: 150,
          createdMS: 195, provider: { preInferenceMS: 87.5, totalMS: 715 } },
        composition: { instructionsBytes: 4000, historyTextBytes: 2000, screenshotBytes: 80_000, commandOutputBytes: 500 },
        webSearches: 1, webSearchIntervals: [{ startedMS: 240, finishedMS: 520 }],
        planUsage: { primaryUsedPercent: 42, secondaryUsedPercent: 18 },
        functionCalls: 1, retries: 0,
        tokens: { input: 5000, cachedInput: 2000, output: 100, reasoningOutput: 20, total: 5100 },
      },
    })
    .add(t1.at + 1010, 'harnessCommandSpawned', { ...r1, toolCallID: cmdID }, { outcome: 'started', modelCallIndex: 1, pid: 1234, running: true })
    .add(t1.at + 1050, 'harnessCommandEnded', { ...r1, toolCallID: cmdID }, { outcome: 'completed', modelCallIndex: 1, code: 0, durationMS: 40, byteCount: 4096, outputTruncated: true })
    .add(t1.at + 1060, 'open', { interactionID: t1.interaction }, { outcome: 'completed', durationMS: 25, open: { disposition: 'ran', bundleID: 'com.apple.Safari', opened: true } })
    .add(t1.at + 1070, 'interactionStarted', { interactionID: id(93) })
    .add(t1.at + 1071, 'submissionAccepted', { interactionID: id(93), submissionID: subSteer }, { outcome: 'started' })
    .add(t1.at + 1075, 'turnSteered', { ...r1, submissionID: subSteer }, { outcome: 'dropped', steerOutcome: 'dropped' })
    .add(t1.at + 1100, 'firstTimelineAnswerPublished', r1)
    .add(t1.at + 1150, 'turnSummary', r1, {
      outcome: 'cancelled', durationMS: 1148,
      codex: { model: 'gpt-6.2-sol', effort: 'low' },
      turn: { preparationMS: 100, imageEncodeMS: 45, encodedImageBytes: 60_000, requestBuildMS: 12, cancelReason: 'userStop', harness: { lastStage: 'tools' } },
    })
    .add(t1.at + 1151, 'runEnded', r1, { outcome: 'cancelled' });
  await l.write(root);
  const session = join(root, 'sessions', id(601).toUpperCase());
  await mkdir(session, { recursive: true });
  await writeFile(join(session, 'text.jsonl'), [
    JSON.stringify({ kind: 'prompt', text: 'Check logs', timestamp: new Date(BASE + 1000).toISOString(), context: { interactionID: t1.interaction } }),
    JSON.stringify({ kind: 'agentStep', text: 'Checking disk now.', timestamp: new Date(BASE + 1500).toISOString(), context: { interactionID: t1.interaction } }),
    JSON.stringify({ kind: 'webSearchQuery', text: 'oko diagnostics', timestamp: new Date(BASE + 1600).toISOString(), context: { interactionID: t1.interaction } }),
    JSON.stringify({ kind: 'toolCall', text: JSON.stringify({ command: 'ls -la', description: 'List files' }), timestamp: new Date(BASE + 1700).toISOString(), context: { interactionID: t1.interaction, toolCallID: cmdID } }),
    JSON.stringify({ kind: 'toolResult', text: JSON.stringify({ status: 'completed', exitCode: 0, truncated: true, output: 'total 8' }), timestamp: new Date(BASE + 1800).toISOString(), context: { interactionID: t1.interaction, toolCallID: cmdID } }),
  ].join('\n') + '\n');

  const { turns } = projectTurns(await readJournal(root), BASE + HOUR);
  assert.equal(turns.length, 1);
  const projected = turns[0];
  assert.equal(projected.source, 'mine');
  assert.equal(projected.build, '11111111-2222-4333-8444-555555555555');
  assert.equal(projected.cancelReason, 'userStop');
  assert.equal(projected.stopped, true);
  assert.equal(projected.prep?.imageEncodeMS, 45);
  assert.equal(projected.prep?.encodedImageBytes, 60_000);
  assert.equal(projected.prep?.requestBuildMS, 12);
  assert.equal(projected.calls[0].sentMS, 89);
  assert.equal(projected.calls[0].createdMS, 195);
  assert.deepEqual(projected.calls[0].socketTiming, { sentMS: 89, firstFrameMS: 120, metadataMS: 120,
    lastFrameBeforeCreatedMS: 150, createdMS: 195, provider: { preInferenceMS: 87.5, totalMS: 715 } });
  assert.equal(projected.calls[0].lastTextMS, 850);
  assert.deepEqual(projected.calls[0].composition, { instructionsBytes: 4000, historyTextBytes: 2000, screenshotBytes: 80_000, commandOutputBytes: 500 });
  assert.deepEqual(projected.calls[0].webSearchIntervals, [{ startedMS: 240, finishedMS: 520 }]);
  assert.deepEqual(projected.calls[0].planUsage, { primaryUsedPercent: 42, secondaryUsedPercent: 18 });
  assert.equal(projected.commands[0].callIndex, 1);
  assert.equal(projected.commands[0].outputBytes, 4096);
  assert.equal(projected.commands[0].outputTruncated, true);
  assert.equal(projected.actions.length, 1);
  assert.equal(projected.actions[0].app, 'com.apple.Safari');
  assert.deepEqual(projected.steers, [{ id: id(93), atMS: 1071, outcome: 'dropped' }]);

  const txt = turnText(await readTurnText(root), t1.interaction);
  assert.deepEqual(txt.steps, ['Checking disk now.']);
  assert.deepEqual(txt.searchQueries, ['oko diagnostics']);
  assert.equal(txt.commands?.length, 1);
  assert.equal(txt.commands?.[0].command, 'ls -la');
  assert.equal(txt.commands?.[0].output, 'total 8');
  assert.equal(txt.commands?.[0].truncated, true);
});

test('turn endpoints need the session and serve only metadata', async t => {
  const root = await useJournal(t);
  const entry = resolve(import.meta.dirname, '../server/index.ts');
  const child = spawn(process.execPath, ['--experimental-strip-types', entry], {
    cwd: resolve(import.meta.dirname, '..'), stdio: ['ignore', 'pipe', 'pipe'],
    env: { ...process.env, P4_PORT: '0', P4_APP_DIAGNOSTICS: root, P4_BENCHMARK_DIR: join(root, 'no-benchmarks') },
  });
  t.after(() => { if (!child.killed) child.kill('SIGTERM'); });
  let output = '';
  const url = await new Promise<string>((done, reject) => {
    const timeout = setTimeout(() => reject(new Error('viewer did not listen')), 8000);
    child.stdout.on('data', (chunk: Buffer) => {
      output += chunk.toString();
      const match = output.match(/Open: (http:\/\/127\.0\.0\.1:\d+\/session\/[a-f0-9]{64})/);
      if (match) { clearTimeout(timeout); done(match[1]); }
    });
    child.on('exit', code => { clearTimeout(timeout); reject(new Error(`viewer exited ${code}`)); });
  });
  const origin = new URL(url).origin;
  assert.equal((await fetch(origin + '/api/turns')).status, 401);
  const cookie = (await fetch(url, { redirect: 'manual' })).headers.get('set-cookie')!.split(';')[0];
  const list = await fetch(origin + '/api/turns', { headers: { Cookie: cookie } });
  assert.equal(list.status, 200);
  const body = await list.json() as { turns: { id: string; events?: unknown }[]; unsent: unknown[] };
  assert.equal(body.turns.length, 9);
  assert.equal(body.turns[0].events, undefined);
  const detail = await fetch(origin + `/api/turns/${id(12)}`, { headers: { Cookie: cookie } });
  assert.equal(detail.status, 200);
  const one = await detail.json() as { id: string; events: { event: string }[] };
  assert.equal(one.id, id(12));
  assert.ok(one.events.some(event => event.event === 'harnessCommandEnded'));
  assert.equal((await fetch(origin + `/api/turns/${id(98)}`, { headers: { Cookie: cookie } })).status, 404);
  assert.equal((await fetch(origin + '/api/turns/not-an-id', { headers: { Cookie: cookie } })).status, 404);
  assert.ok(!JSON.stringify(body).includes('SECRET') && !JSON.stringify(one).includes('SECRET'), 'records carry no text');
  // Text has its own endpoints, behind the same session.
  assert.equal((await fetch(origin + '/api/turns/text')).status, 401);
  assert.equal((await fetch(origin + `/api/turns/${id(11)}/text`)).status, 401);
  const questions = await (await fetch(origin + '/api/turns/text', { headers: { Cookie: cookie } })).json() as { questions: Record<string, string> };
  assert.equal(questions.questions[id(11)], 'SECRET spoken question');
  const text = await (await fetch(origin + `/api/turns/${id(11)}/text`, { headers: { Cookie: cookie } })).json() as { answer: string };
  assert.equal(text.answer, 'SECRET answer');
  assert.equal((await fetch(origin + '/api/turns/text/text', { headers: { Cookie: cookie } })).status, 404);
});

test('slice 8 ledger fallback reads historical ledger-only launches and imports benchmark runs', async t => {
  const { readBenchmarks } = await import('../server/benchmarks.ts');
  const root = await tempRoot();
  t.after(() => rm(root, { recursive: true, force: true }));

  // Ledger-only launch (simulates events-* aged out after 7 days while ledger-* remains up to 90 days)
  const lid = id(81).toUpperCase();
  const tid = id(82);
  const rid = id(582);
  const rows = [
    { sequence: 1, timestamp: new Date(BASE - 10 * 86_400_000).toISOString(), elapsedMilliseconds: 0, event: 'captureStarted', context: { launchID: lid }, details: { outcome: 'started', launchKind: 'app', build: { imageUUID: 'old-build-1111' } } },
    { sequence: 2, timestamp: new Date(BASE - 10 * 86_400_000 + 1000).toISOString(), elapsedMilliseconds: 1000, event: 'interactionStarted', context: { launchID: lid, interactionID: tid }, details: {} },
    { sequence: 15, timestamp: new Date(BASE - 10 * 86_400_000 + 2100).toISOString(), elapsedMilliseconds: 2100, event: 'harnessModelCall', context: { launchID: lid, interactionID: tid, runID: rid }, details: { outcome: 'completed', durationMS: 900, modelCall: { index: 1, startedAtTurnMS: 100, createdMS: 250, firstTextMS: 700, finishedMS: 900, tokens: { input: 5000, cachedInput: 2500, output: 40, total: 5040 } } } },
    { sequence: 40, timestamp: new Date(BASE - 10 * 86_400_000 + 2200).toISOString(), elapsedMilliseconds: 2200, event: 'turnSummary', context: { launchID: lid, interactionID: tid, runID: rid }, details: { outcome: 'completed', durationMS: 1100, codex: { model: 'gpt-6.2-sol', effort: 'low' }, turn: { preparationMS: 100 } } },
  ];
  await writeFile(join(root, `ledger-${lid}-00000.jsonl`), rows.map(r => JSON.stringify(r)).join('\n') + '\n');

  const journal = await readJournal(root);
  assert.equal(journal.launches.length, 1);
  assert.equal(journal.launches[0].fromLedger, true);
  assert.deepEqual(journal.launches[0].gaps, [], 'ledger-only launches do not flag filtered noise as dropped gaps');
  const { turns } = projectTurns(journal, BASE + HOUR);
  assert.equal(turns.length, 1);
  assert.equal(turns[0].source, 'mine');
  assert.equal(turns[0].build, 'old-build-1111');
  assert.equal(turns[0].calls.length, 1);
  assert.equal(turns[0].model, 'gpt-6.2-sol');
  assert.equal(turns[0].effort, 'low');
  assert.deepEqual(turnCost(turns[0]), { dollars: 0.00565, partial: false });

  // Benchmark run import
  const benchRoot = join(root, 'benchmarks', '2026-11-20-sample');
  await mkdir(benchRoot, { recursive: true });
  await writeFile(join(benchRoot, 'results.json'), JSON.stringify({
    conditions: { model: 'gpt-6-luna', effort: 'medium', rounds: 1 },
    startedAt: '2026-11-20T05:00:00Z',
    finishedAt: '2026-11-20T05:01:00Z',
    runner: { commit: 'abc12345' },
    turns: [{
      task: 'quick-math', round: 1, turn: 1, setup: 'direct',
      say: 'What is 17 times 19?',
      answer: '323.',
      outcome: 'completed',
      calls: [{
        call: { index: 1 }, startedAtTurnMS: 50, connectedMS: 20, createdMS: 220, firstTextMS: 600, finishedMS: 750,
        connection: 'warm', images: 1, imageBytes: 50_000, requestBytes: 60_000,
        tokens: { input: 4000, cachedInput: 2000, output: 12, reasoningOutput: 0 },
        webSearches: 0, functionCalls: 0,
      }],
      summary: { durationMS: 800, outcome: 'completed', agent: { model: 'gpt-6.2-sol', effort: 'low' }, turn: { preparationMS: 50 } },
      timing: { firstWordMS: 650, finishedMS: 800, turnStartedMS: 0 },
      timeline: [{ event: 'turnSummary', ms: 800, durationMS: 800, outcome: 'completed' }],
    }],
  }));
  const imported = await readBenchmarks(join(root, 'benchmarks'));
  assert.equal(imported.turns.length, 1);
  assert.equal(imported.turns[0].source, 'benchmark');
  assert.equal(imported.turns[0].build, 'abc12345');
  assert.equal(imported.turns[0].model, 'gpt-6.2-sol');
  assert.equal(imported.turns[0].effort, 'low');
  assert.equal(imported.turns[0].firstWordMS, 650);
  assert.equal(imported.turns[0].totalMS, 800);
  assert.equal(imported.questions[imported.turns[0].id], '[quick-math] What is 17 times 19?');
  assert.equal(imported.texts.get(imported.turns[0].id)?.answer, '323.');
});

