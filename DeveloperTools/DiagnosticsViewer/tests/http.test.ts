import assert from 'node:assert/strict';
import { test } from 'node:test';
import { spawn } from 'node:child_process';
import { resolve } from 'node:path';
import { once } from 'node:events';
import { request } from 'node:http';

test('local server rejects unauthenticated, wrong-origin, and mutating requests', async t => {
  const entry = resolve(import.meta.dirname, '../server/index.ts');
  const child = spawn(process.execPath, ['--experimental-strip-types', entry], {
    cwd: resolve(import.meta.dirname, '..'), stdio: ['ignore', 'pipe', 'pipe'],
    env: { ...process.env, P4_PORT: '0' },
  });
  t.after(() => { if (!child.killed) child.kill('SIGTERM'); });
  let output = '';
  const url = await new Promise<string>((resolveUrl, reject) => {
    const timeout = setTimeout(() => reject(new Error('Local inspector failed to listen')), 8000);
    child.stdout.on('data', (chunk: Buffer) => {
      output += chunk.toString();
      const match = output.match(/Open: (http:\/\/127\.0\.0\.1:\d+\/session\/[a-f0-9]{64})/);
      if (match) { clearTimeout(timeout); resolveUrl(match[1]); }
    });
    child.on('exit', code => { clearTimeout(timeout); reject(new Error(`Viewer exited ${code}`)); });
  });
  const root = new URL(url).origin;
  const unauth = await fetch(root + '/api/overview');
  assert.equal(unauth.status, 401);
  assert.ok((unauth.headers.get('content-security-policy') || '').includes("default-src 'none'"));
  const session = await fetch(url, { redirect: 'manual' });
  assert.equal(session.status, 303);
  const crossSiteEntry = await fetch(url, {
    redirect: 'manual', headers: { 'Sec-Fetch-Site': 'cross-site' },
  });
  assert.equal(crossSiteEntry.status, 303);
  const cookie = session.headers.get('set-cookie')?.split(';')[0];
  assert.ok(cookie?.startsWith('companion_p4_session='));
  assert.ok((session.headers.get('set-cookie') || '').includes('HttpOnly'));
  const good = await fetch(root + '/api/overview', { headers: { Cookie: cookie! } });
  assert.equal(good.status, 200);
  const runtime = await fetch(root + '/api/runtime-status', { headers: { Cookie: cookie! } });
  assert.equal(runtime.status, 200);
  const runtimeBody = await runtime.json() as Record<string, unknown>;
  assert.equal(typeof runtimeBody.installed, 'boolean');
  assert.ok(!JSON.stringify(runtimeBody).includes('selectedApps'));
  const unknownTrace = await fetch(root + '/api/traces/live-aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/tool-content', {
    headers: { Cookie: cookie! },
  });
  assert.equal(unknownTrace.status, 404);
  assert.equal((await fetch(root + '/api/traces/live-aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/tool-content')).status, 401);
  assert.equal((await fetch(root + '/api/traces/live-aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa/messages')).status, 401);
  const body = await good.json() as Record<string, unknown>;
  assert.ok(Array.isArray(body.traces));
  assert.ok(!JSON.stringify(body).includes('capturedPrompt'));
  const wrongOrigin = await fetch(root + '/api/overview', {
    headers: { Cookie: cookie!, Origin: 'https://malicious.example' },
  });
  assert.equal(wrongOrigin.status, 403);
  const crossSiteAPI = await fetch(root + '/api/overview', {
    headers: { Cookie: cookie!, 'Sec-Fetch-Site': 'cross-site' },
  });
  assert.equal(crossSiteAPI.status, 403);
  const topLevelNavigation = await new Promise<number>((resolveStatus, reject) => {
    const response = request(root + '/', { headers: { Cookie: cookie!,
      'Sec-Fetch-Site': 'cross-site', 'Sec-Fetch-Mode': 'navigate', 'Sec-Fetch-Dest': 'document' },
    }, res => { res.resume(); resolveStatus(res.statusCode || 0); });
    response.on('error', reject);
    response.end();
  });
  assert.equal(topLevelNavigation, 200);
  const wrongHost = await new Promise<number>((resolveStatus, reject) => {
    const response = request(root + '/api/overview', {
      headers: { Cookie: cookie!, Host: 'remote.example:1234' },
    }, res => { res.resume(); resolveStatus(res.statusCode || 0); });
    response.on('error', reject);
    response.end();
  });
  assert.equal(wrongHost, 403);
  const mutation = await fetch(root + '/api/overview', {
    method: 'POST', headers: { Cookie: cookie! }, body: '{}',
  });
  assert.equal(mutation.status, 405);
  assert.equal((await fetch(root + '/api/traces/%2e%2e%2f%2e%2e%2fetc', { headers: { Cookie: cookie! } })).status, 404);
  const valid = await fetch(root + '/api/traces/repeat-1', { headers: { Cookie: cookie! } });
  assert.equal(valid.status, 200);
  const details = await valid.json() as Record<string, unknown>;
  assert.ok(Array.isArray(details.stages));
  assert.ok(!JSON.stringify(details).includes('PRIVATE_PROMPT'));
  child.kill('SIGTERM');
  await once(child, 'exit');
});
