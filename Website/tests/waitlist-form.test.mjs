import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { runInNewContext } from 'node:vm';

const source = await readFile(new URL('../site/waitlist.js', import.meta.url), 'utf8');

function mount(fetchRequest, valid = true) {
  const email = { value: 'test@example.com', readOnly: false };
  const button = { disabled: true, textContent: 'Join the waitlist' };
  const status = { textContent: '', dataset: {} };
  const events = [];
  let submit;
  const form = {
    elements: { email, website: { value: '' } },
    querySelector: () => button,
    addEventListener: (_, listener) => { submit = listener; },
    reportValidity: () => valid,
    setAttribute() {}, removeAttribute() {},
    reset: () => { email.value = ''; },
    dispatchEvent: (event) => { events.push(event); },
  };
  runInNewContext(source, {
    document: { querySelector: (selector) => selector === '#waitlist-form' ? form : status },
    fetch: fetchRequest, AbortSignal, CustomEvent,
  });
  return { email, button, status, events, submit: () => submit({ preventDefault() {} }) };
}

test('a confirmed signup celebrates once and keeps the submitted email stable while pending', async () => {
  let complete;
  let requests = 0;
  const view = mount(() => { requests++; return new Promise((resolve) => { complete = resolve; }); });
  assert.equal(view.button.disabled, false);
  const pending = view.submit();
  assert.equal(view.email.readOnly, true);
  assert.equal(view.button.disabled, true);
  await view.submit();
  assert.equal(requests, 1);
  assert.equal(view.events.length, 0);
  complete(Response.json({ message: 'You’re on the list.' }));
  await pending;
  assert.equal(view.status.dataset.state, 'success');
  assert.equal(view.events.length, 1);
  assert.equal(view.events[0].type, 'waitlist:joined');
  assert.equal(view.events[0].bubbles, true);
  assert.equal(view.email.value, '');
  assert.equal(view.email.readOnly, false);
  assert.equal(view.button.disabled, false);
});

test('failed and uncertain signups preserve the address and never celebrate', async () => {
  for (const response of [
    async () => Response.json({ message: 'Try again shortly.' }, { status: 503 }),
    async () => { throw new Error('Network unavailable'); },
  ]) {
    const view = mount(response);
    await view.submit();
    assert.equal(view.events.length, 0);
    assert.equal(view.status.dataset.state, 'error');
    assert.equal(view.email.value, 'test@example.com');
    assert.equal(view.email.readOnly, false);
    assert.equal(view.button.disabled, false);
  }
});

test('invalid form fields do not submit or celebrate', async () => {
  const view = mount(() => assert.fail('Invalid form submitted'), false);
  await view.submit();
  assert.equal(view.events.length, 0);
  assert.equal(view.email.readOnly, false);
});
