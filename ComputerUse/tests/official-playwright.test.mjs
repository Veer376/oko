import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { Runtime } from '../dist/runtime/runtime.js';
import {
  NativeAndOfficialBrowserProvider,
  OfficialPlaywrightProvider,
  officialPlaywrightLaunch,
} from '../dist/browser/official-playwright.js';
import { validateNative } from '../dist/native/contract.js';

const cli = process.env.COMPANION_PLAYWRIGHT_TEST_CLI;
const native = () => ({
  async call(method) {
    if (method === 'list_apps') return [{ id: 'native-fixture' }];
    throw Error('Unexpected native operation');
  },
  async revoke() {},
  async close() {},
});
const text = (output) =>
  output.content
    .filter((item) => item.type === 'text')
    .map((item) => item.text)
    .join('\n');

test('upstream Playwright extension uses only published flags and the named profile', () => {
  const manual = officialPlaywrightLaunch({ mode: 'extension', profileDirName: 'Profile 2' });
  assert.deepEqual(manual.args, [
    '--extension',
    '--browser',
    'chrome',
    '--profile-dir-name',
    'Profile 2',
  ]);
  assert.deepEqual(manual.extraEnv, {});
  assert.equal(manual.args.includes('--no-tab-group'), false);
  assert.equal(manual.args.includes('--background'), false);
  assert.equal(manual.args.includes('--user-data-dir'), false);
  const token = 'a'.repeat(43);
  const paired = officialPlaywrightLaunch({ mode: 'extension', profileDirName: 'Default', token });
  assert.deepEqual(paired.extraEnv, { PLAYWRIGHT_MCP_EXTENSION_TOKEN: token });
  assert.ok(!paired.args.includes(token), 'Never expose the token in process arguments');
  const isolated = officialPlaywrightLaunch({ mode: 'isolated' });
  assert.deepEqual(isolated.extraEnv, {}, 'Token is never forwarded in isolated mode');
  assert.deepEqual(isolated.args, ['--browser', 'chrome', '--headless', '--isolated']);
});

test('extension mode refuses ambiguous profiles and invalid token values', () => {
  for (const name of ['', 'Guest', '../Default', 'Profile 1 --no-tab-group', 'Profile 0']) {
    assert.throws(() => officialPlaywrightLaunch({ mode: 'extension', profileDirName: name }));
  }
  assert.throws(() =>
    officialPlaywrightLaunch({
      mode: 'extension',
      profileDirName: 'Default',
      token: 'token\nmalformed',
    }),
  );
});

test('browser methods are validated and never reach unconfigured native driver', async (t) => {
  const provider = new NativeAndOfficialBrowserProvider(native());
  const runtime = new Runtime(provider);
  t.after(() => runtime.close());
  assert.throws(() => validateNative('browser_tabs', { action: 'close', index: 0 }));
  assert.throws(() => validateNative('browser_navigate', { url: 'file:///etc/passwd' }));
  assert.throws(() => validateNative('browser_click', { target: '' }));
  const result = await runtime.execute('await cua.browser.tabs({action:"list"})');
  assert.equal(result.isError, true);
  assert.match(text(result), /Browser unavailable/);
  const apps = await runtime.execute('nodeRepl.write(await cua.listApps({emit:false}))');
  assert.equal(apps.isError, undefined);
  assert.match(text(apps), /native-fixture/);
});

test(
  'official Playwright works through the original cua_repl_js kernel in isolated Chrome',
  { skip: !cli, timeout: 25000 },
  async (t) => {
    const server = createServer((request, response) => {
      response.setHeader('Content-Type', 'text/html; charset=utf-8');
      response.end(
        '<title>Companion isolated test</title><h1>Safe fixture</h1><label>Name <input id="name"></label><button id="action" onclick="document.getElementById(\'result\').textContent=\'clicked\'">Do action</button><span id="result">ready</span>',
      );
    });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    t.after(() => server.close());
    const browser = new OfficialPlaywrightProvider(cli);
    const runtime = new Runtime(new NativeAndOfficialBrowserProvider(native(), browser));
    t.after(() => runtime.close());
    const url = `http://127.0.0.1:${server.address().port}/fixture`;
    const first = await runtime.execute(
      `nodeRepl.write(await cua.browser.navigate(${JSON.stringify(url)}))`,
      15000,
    );
    assert.equal(first.isError, undefined, text(first));
    const snapshot = await runtime.execute('nodeRepl.write(await cua.browser.snapshot())', 15000);
    assert.equal(snapshot.isError, undefined, text(snapshot));
    assert.match(text(snapshot), /Safe fixture/);
    const input = await runtime.execute(
      'await cua.browser.type("#name","browser bridge");await cua.browser.click("#action");nodeRepl.write(await cua.browser.snapshot())',
      15000,
    );
    assert.equal(input.isError, undefined, text(input));
    assert.match(text(input), /browser bridge/);
    assert.match(text(input), /clicked/);
    const tabs = await runtime.execute(
      'nodeRepl.write(await cua.browser.tabs({action:"list"}))',
      15000,
    );
    assert.equal(tabs.isError, undefined, text(tabs));
    assert.match(text(tabs), /fixture/);
    await runtime.retire('reset');
    const recovered = await runtime.execute(
      'nodeRepl.write(await cua.browser.tabs({action:"list"}))',
      15000,
    );
    assert.equal(recovered.isError, undefined, text(recovered));
  },
);

test(
  'Stop retires a pending Playwright click and forbids its delayed effect',
  { skip: !cli, timeout: 20000 },
  async (t) => {
    let deliveryCount = 0;
    const server = createServer((request, response) => {
      if (request.url === '/clicked') {
        deliveryCount++;
        response.end('ack');
        return;
      }
      response.setHeader('Content-Type', 'text/html; charset=utf-8');
      response.end(
        "<h1>Deferred owned page</h1><button id=\"late\" disabled onclick=\"fetch('/clicked', { method: 'POST' })\">Deferred click</button><script>setTimeout(() => document.querySelector('#late').disabled=false,2500)</script>",
      );
    });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    t.after(() => server.close());
    const runtime = new Runtime(
      new NativeAndOfficialBrowserProvider(native(), new OfficialPlaywrightProvider(cli)),
    );
    t.after(() => runtime.close());
    const url = `http://127.0.0.1:${server.address().port}/deferred`;
    const navigation = await runtime.execute(
      `await cua.browser.navigate(${JSON.stringify(url)})`,
      15000,
    );
    assert.equal(navigation.isError, undefined, text(navigation));
    const pending = runtime.execute('await cua.browser.click("#late")', 10000);
    await new Promise((resolve) => setTimeout(resolve, 200));
    await runtime.retire('stop');
    const stopped = await pending;
    assert.equal(stopped.isError, true);
    await new Promise((resolve) => setTimeout(resolve, 2900));
    assert.equal(deliveryCount, 0, 'No click may arrive after the retired browser worker');
    const next = await runtime.execute(
      'nodeRepl.write(await cua.browser.tabs({action:"list"}))',
      15000,
    );
    assert.equal(next.isError, undefined, text(next));
  },
);
