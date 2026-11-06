import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, rm, symlink } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { capturedToolContent, projectToolRows } from '../server/tool-content.ts';

const a = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
const b = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
const c = 'cccccccc-cccc-cccc-cccc-cccccccccccc';
const session = 'dddddddd-dddd-dddd-dddd-dddddddddddd';
const record = (interactionID: string, toolCallID: string, kind: string, payload: unknown) => ({
  timestamp: '2026-11-06T12:00:00Z', kind,
  context: { interactionID, toolCallID }, text: JSON.stringify(payload),
});

test('tool payload projection never crosses interaction or tool identity', () => {
  const rows = [
    record(a, b, 'toolCall', {name:'cua_repl_js',namespace:'cua_repl',arguments:{code:'await cua.getState()'}}),
    record(a, b, 'toolResult', {success:false, contentItems:[{type:'text',text:'rejected'}]}),
    record(a, c, 'toolCall', {name:'other',arguments:{code:'LEAKED_OTHER_TOOL'}}),
    record(c, b, 'toolCall', {name:'other',arguments:{code:'LEAKED_OTHER_INTERACTION'}}),
  ];
  const projected = projectToolRows(rows, a, [b]);
  assert.equal(projected.length, 1);
  assert.equal(projected[0].name, 'cua_repl_js');
  assert.equal(projected[0].arguments?.code, 'await cua.getState()');
  assert.equal(projected[0].response?.contentItems[0].text, 'rejected');
  assert.equal(projected[0].response?.success, false);
  assert.ok(!JSON.stringify(projected).includes('LEAKED_'));
});

test('exact capture reader uses bounded private session files and refuses symlinks', async t => {
  const root = await mkdtemp(join(tmpdir(), 'companion-content-test-'));
  t.after(async () => { await rm(root, { recursive: true, force: true }); });
  const sessions = join(root, 'sessions');
  await mkdir(join(sessions, session), { recursive: true, mode: 0o700 });
  const fixture = join(sessions, session, 'text.jsonl');
  await writeFile(fixture, [
    record(a, b, 'toolCall', {name:'cua_repl_js',arguments:{code:'const x = 1;'}}),
    record(a, b, 'toolResult', {success:true,contentItems:[{type:'text',text:'ok'}]}),
    record(c, c, 'toolCall', {name:'foreign',arguments:{code:'CROSS_INTERACTION'}}),
  ].map(line => JSON.stringify(line)).join('\n') + '\n', { mode: 0o600 });
  const paths = { app: root, evidence: root, backend: root, timelineScript: '/none' };
  const good = await capturedToolContent(a, [b], paths);
  assert.equal(good.calls.length, 1);
  assert.equal(good.calls[0].arguments?.code, 'const x = 1;');
  assert.equal(good.calls[0].response?.success, true);
  assert.ok(!JSON.stringify(good).includes('CROSS_INTERACTION'));
  assert.deepEqual((await capturedToolContent(a, [c], paths)).calls, []);
  await rm(fixture);
  await symlink('/etc/passwd', fixture);
  assert.deepEqual((await capturedToolContent(a, [b], paths)).calls, []);
});

test('large captures keep the latest complete tool values visible without reading the whole file', async t => {
  const root = await mkdtemp(join(tmpdir(), 'companion-content-tail-'));
  t.after(async () => { await rm(root, { recursive: true, force: true }); });
  const folder = join(root, 'sessions', session);
  await mkdir(folder, { recursive: true, mode: 0o700 });
  // Simulate older verbose output exceeding the viewer's 3 MB read window.
  const stale = JSON.stringify({kind:'transcript',text:'x'.repeat(3_100_000)}) + '\n';
  const latest = [
    record(a, b, 'toolCall', {name:'cua_repl_js',arguments:{code:'fresh-code()'}}),
    record(a, b, 'toolResult', {success:false,contentItems:[{type:'text',text:'fresh-error'}]}),
  ].map(line => JSON.stringify(line)).join('\n') + '\n';
  await writeFile(join(folder, 'text.jsonl'), stale + latest, {mode:0o600});
  const paths = { app: root, evidence: root, backend: root, timelineScript: '/none' };
  const result = await capturedToolContent(a, [b], paths);
  assert.equal(result.calls.length, 1);
  assert.equal(result.calls[0].arguments?.code, 'fresh-code()');
  assert.equal(result.calls[0].response?.contentItems[0].text, 'fresh-error');
});
