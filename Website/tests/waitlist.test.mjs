import test from 'node:test';
import assert from 'node:assert/strict';
import { handleWaitlist } from '../server/waitlist.mjs';
import { saveSignup } from '../server/supabase-waitlist.mjs';
import api from '../../api/waitlist.mjs';

const origin = 'https://withoko.com';
const request = (input = { email: ' Test+beta@Example.COM ' }, options = {}) => new Request(`${origin}/api/waitlist`, {
  method: 'POST', headers: { origin, 'content-type': 'application/json' }, body: JSON.stringify(input), ...options,
});
const handle = (req, submit = async () => true) => handleWaitlist(req, { allowedOrigins: [origin], submit });

test('normalizes email and acknowledges only after storage accepts it', async () => {
  let stored;
  const response = await handle(request(), async (value) => { stored = value; return true; });
  assert.equal(response.status, 200);
  assert.equal(stored.email, 'test+beta@example.com');
  assert(stored.signal instanceof AbortSignal);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.equal(response.headers.get('access-control-allow-origin'), null);
  assert.match((await response.json()).message, /on the list/);
});

test('accepts common valid addresses', async () => {
  for (const email of ['first.last@example.co.uk', "o'brien@sub.example.com", 'x+y@example.com']) {
    assert.equal((await handle(request({ email }))).status, 200, email);
  }
});

test('rejects invalid emails before touching storage', async () => {
  for (const email of ['', 'x', 'a@b', 'a b@example.com', '.a@example.com', 'a.@example.com', 'a..b@example.com', 'a@-example.com', 'a@example..com', 'x'.repeat(65) + '@example.com', 'x@example.com\r\nBcc: x@example.com', 123, null]) {
    const response = await handle(request({ email }), () => assert.fail('Invalid email reached storage'));
    assert.equal(response.status, 422, String(email));
  }
  for (const input of [null, [], {}, { email: 'a@example.com', website: {} }]) {
    assert.equal((await handle(request(input))).status, 422);
  }
});

test('only POST with an allowed explicit origin and JSON reaches storage', async () => {
  const submit = () => assert.fail('Rejected request reached storage');
  const get = await handle(new Request(`${origin}/api/waitlist`), submit);
  assert.equal(get.status, 405);
  assert.equal(get.headers.get('allow'), 'POST');
  for (const spoofed of ['https://evil.example', 'https://withoko.com.evil.example', 'null', '']) {
    const req = request({}, { headers: { origin: spoofed, 'content-type': 'application/json' } });
    assert.equal((await handle(req, submit)).status, 403);
  }
  assert.equal((await handle(request({}, { headers: { 'content-type': 'application/json' } }), submit)).status, 403);
  assert.equal((await handle(request({}, { headers: { origin, 'content-type': 'text/plain' } }), submit)).status, 415);
});

test('rejects malformed, missing, and oversized bodies including streamed bodies', async () => {
  assert.equal((await handle(request({}, { body: '{' }))).status, 400);
  assert.equal((await handle(request({}, { body: null }))).status, 400);
  assert.equal((await handle(request({}, { headers: { origin, 'content-type': 'application/json', 'content-length': '1025' } }))).status, 413);
  const stream = new ReadableStream({ start(controller) { controller.enqueue(new Uint8Array(1025)); controller.close(); } });
  assert.equal((await handle(request({}, { body: stream, duplex: 'half' }))).status, 413);
});

test('honeypot does not record email', async () => {
  const result = await handle(request({ email: 'bot@example.com', website: 'https://spam.example' }), () => assert.fail('Honeypot reached storage'));
  assert.equal(result.status, 200);
});

test('rate limit is retryable and never acknowledges storage failure', async (t) => {
  const limited = await handle(request(), async () => false);
  assert.equal(limited.status, 429);
  assert.equal(limited.headers.get('retry-after'), '3600');
  const logs = [];
  t.mock.method(console, 'error', (message) => logs.push(message));
  const failed = await handle(request(), async () => { throw new Error('secret key and test@example.com'); });
  assert.equal(failed.status, 503);
  assert.doesNotMatch(JSON.stringify([logs, await failed.json()]), /secret key|test@example.com/);
});

test('cancelled requests do not begin storage', async (t) => {
  t.mock.method(console, 'error', () => {});
  const controller = new AbortController();
  const req = request(undefined, { signal: controller.signal });
  controller.abort();
  assert.equal((await handle(req, () => assert.fail('Cancelled request reached storage'))).status, 503);
});

const environment = {
  SUPABASE_URL: 'https://project.supabase.co',
  SUPABASE_SECRET_KEY: 'sb_secret_test_only',
  WAITLIST_IP_SALT: 'a-test-only-salt-with-at-least-32-characters',
};
const signup = { email: 'test@example.com', clientAddress: '192.0.2.7', signal: new AbortController().signal };

test('storage sends only email and a daily HMAC to the server-only RPC', async () => {
  let payload;
  const accepted = await saveSignup(signup, environment, async (url, options) => {
    assert.equal(String(url), 'https://project.supabase.co/rest/v1/rpc/join_waitlist');
    assert.equal(options.headers.apikey, environment.SUPABASE_SECRET_KEY);
    assert.equal(options.method, 'POST');
    payload = JSON.parse(options.body);
    assert.equal(payload.signup_email, signup.email);
    assert.match(payload.client_fingerprint, /^[a-f0-9]{64}$/);
    assert(!options.body.includes(signup.clientAddress));
    assert(options.signal instanceof AbortSignal);
    return Response.json(true);
  });
  assert.equal(accepted, true);
  assert.equal(await saveSignup(signup, environment, async (_, options) => {
    assert.equal(JSON.parse(options.body).client_fingerprint, payload.client_fingerprint);
    return Response.json(false);
  }), false);
});

test('storage fails closed for invalid configuration and missing trusted client address', async () => {
  for (const env of [{}, { ...environment, WAITLIST_IP_SALT: 'short' }, { ...environment, SUPABASE_URL: 'http://example.com' }, { ...environment, SUPABASE_URL: 'https://example.com/other' }]) {
    await assert.rejects(saveSignup(signup, env, () => assert.fail('Invalid configuration made a request')));
  }
  await assert.rejects(saveSignup({ ...signup, clientAddress: undefined }, environment));
});

test('storage maps HTTP errors and unexpected responses to failures', async () => {
  for (const result of [new Response('private error details', { status: 403 }), Response.json({ error: 'failed' }), Response.json(null)]) {
    await assert.rejects(saveSignup(signup, environment, async () => result));
  }
});

test('Vercel entry uses a Web-standard request and preserves method restrictions', async () => {
  assert.equal((await api.fetch(new Request(`${origin}/api/waitlist`))).status, 405);
});
