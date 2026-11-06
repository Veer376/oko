import { test } from 'node:test';
import assert from 'node:assert/strict';
import { observeInteraction } from '../server/observability.ts';

const a = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
const b = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
const row = (s: number, event: string, extra: Record<string, unknown> = {}) => ({
  sequence:s+1, event, timestamp:new Date(Date.parse('2026-11-06T12:00:00Z') + s * 1000).toISOString(), ...extra,
});

test('observability uses real same-process boundaries and does not double-count overlapping tools', () => {
  const observations = observeInteraction([
    row(0,'interactionStarted'), row(1,'shortcutPressed'), row(3,'shortcutReleased'),
    row(5,'submissionAccepted'), row(7,'turnAcknowledged'), row(9,'firstReasoningEvent'),
    row(10,'toolReceived',{context:{toolCallID:a}}),
    row(12,'toolReceived',{context:{toolCallID:b}}),
    row(14,'toolCompleted',{context:{toolCallID:a},details:{durationMS:4000}}),
    row(16,'toolCompleted',{context:{toolCallID:b},details:{durationMS:4000}}),
    row(20,'interactionCompleted'),
  ]);
  assert.equal(observations.totalMs,20000);
  assert.equal(observations.inputToAckMs,6000);
  assert.equal(observations.inputOrigin,'shortcut');
  assert.equal(observations.releaseToSubmissionMs,2000);
  assert.equal(observations.acknowledgeToFirstSignalMs,2000);
  assert.equal(observations.agentWindowMs,13000);
  assert.equal(observations.toolWallMs,6000);
  assert.equal(observations.unclassifiedAgentMs,7000);
  assert.deepEqual(observations.tools.map(t => t.durationMs),[4000,4000]);
  assert.deepEqual(observations.tools.map(t => t.outcome),['completed','completed']);
});

test('incomplete interactions never invent total duration or idle/thinking time', () => {
  const observations = observeInteraction([
    row(0,'submissionAccepted'), row(3,'turnAcknowledged'),
    row(7,'toolReceived',{context:{toolCallID:a}}),
  ]);
  assert.equal(observations.inputOrigin,'submission');
  assert.equal(observations.inputToAckMs,3000);
  assert.equal(observations.totalMs,null);
  assert.equal(observations.agentWindowMs,null);
  assert.equal(observations.toolWallMs,null);
  assert.equal(observations.unclassifiedAgentMs,null);
  assert.equal(observations.tools[0].outcome,'pending');
});

test('preserved model signal time wins over delayed journal emission', () => {
  const events = [
    {...row(0,'submissionAccepted'),elapsedMilliseconds:1000},
    {...row(2,'turnAcknowledged'),elapsedMilliseconds:3000},
    {...row(8,'firstReasoningEvent',{details:{observedElapsedMS:4100}}),elapsedMilliseconds:9000},
    {...row(12,'interactionCompleted'),elapsedMilliseconds:13000},
  ];
  const observed = observeInteraction(events);
  assert.equal(observed.inputToAckMs,2000);
  assert.equal(observed.acknowledgeToFirstSignalMs,1100,
    'Do not misreport the journal flush delay as model response latency');
  assert.equal(observed.agentWindowMs,10000);
});

test('first-activity chooses earliest actual reasoning/tool/answer observation, not journal order', () => {
  const events = [
    {...row(0,'submissionAccepted'),elapsedMilliseconds:1000},
    {...row(2,'turnAcknowledged'),elapsedMilliseconds:3000},
    {...row(4,'firstToolActivity',{details:{observedElapsedMS:10000}}),elapsedMilliseconds:11000},
    {...row(8,'firstReasoningEvent',{details:{observedElapsedMS:5000}}),elapsedMilliseconds:12000},
    {...row(13,'interactionCompleted'),elapsedMilliseconds:14000},
  ];
  assert.equal(observeInteraction(events).acknowledgeToFirstSignalMs,2000);
  const answerOnly = observeInteraction([
    row(0,'submissionAccepted'),row(2,'turnAcknowledged'),
    row(4,'firstAnswerReceived'),row(6,'runCompleted'),
  ]);
  assert.equal(answerOnly.acknowledgeToFirstSignalMs,2000);
});

test('tool call wall duration includes admission waits while inner execution remains separate', () => {
  const result = observeInteraction([
    row(0,'submissionAccepted'),row(1,'turnAcknowledged'),
    row(5,'toolReceived',{context:{toolCallID:a}}),
    row(9,'toolCompleted',{context:{toolCallID:a},details:{durationMS:1000}}),
    row(15,'interactionCompleted'),
  ]);
  assert.equal(result.tools[0].durationMs,4000);
  assert.equal(result.tools[0].executionMs,1000);
  assert.equal(result.toolWallMs,4000);
  assert.equal(result.unclassifiedAgentMs,10000);
});
