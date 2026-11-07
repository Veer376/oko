import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { Runtime } from '../dist/runtime/runtime.js';
import { HostAuthority } from '../dist/lifecycle/host-authority.js';
import { trustedInvocationSchema } from '../dist/browser/trusted-invocation.js';
import {
  NativeAndOfficialBrowserProvider,
  OfficialPlaywrightProvider,
} from '../dist/browser/official-playwright.js';

const run = promisify(execFile);
const cli = process.env.COMPANION_PLAYWRIGHT_EXTENSION_CLI;
const profilePath = process.env.COMPANION_PLAYWRIGHT_EXTENSION_PROFILE;
const helperPath = process.env.COMPANION_BROWSER_FOREGROUND_HELPER;
const corePath = process.env.COMPANION_TEST_PLAYWRIGHT_CORE;
const fixtureURL = process.env.COMPANION_TEST_FIXTURE_URL;
const cdpPort = Number(process.env.COMPANION_TEST_CDP_PORT);
const chromePID = Number(process.env.COMPANION_TEST_CHROME_PID);
const enabled = Boolean(
  cli &&
  profilePath &&
  helperPath &&
  corePath &&
  fixtureURL &&
  Number.isSafeInteger(cdpPort) &&
  cdpPort > 0 &&
  Number.isSafeInteger(chromePID) &&
  chromePID > 0,
);

const native = () => ({
  async call() {
    throw Error('No native effects permitted in browser-only QA');
  },
  async revoke() {},
  async close() {},
});
const output = (response) =>
  response.content
    ?.filter((item) => item.type === 'text')
    .map((item) => item.text)
    .join('\n') ?? '';

async function activateChrome() {
  const source = process.env.COMPANION_TEST_ACTIVATE_SWIFT;
  if (!source) throw Error('Test Chrome activation helper must be explicit');
  await run('/usr/bin/swift', [source, String(chromePID)], { timeout: 5000 });
}

test(
  'cua.browser.currentTab resolves exact authorized foreground tab, then operates it',
  {
    skip: !enabled,
    timeout: 90000,
  },
  async (t) => {
    const { chromium } = await import(corePath);
    const browser = await chromium.connectOverCDP(`http://127.0.0.1:${cdpPort}`);
    t.after(() => browser.close());
    const ownedURL = new URL(fixtureURL);
    assert.equal(ownedURL.hostname, '127.0.0.1');
    const pages = browser.contexts()[0].pages();
    assert.ok(
      pages.some((page) => page.url() === ownedURL.href),
      'Synthetic foreground fixture must exist',
    );
    const provider = new NativeAndOfficialBrowserProvider(
      native(),
      new OfficialPlaywrightProvider(cli, process.execPath, {
        mode: 'paired_test',
        profilePath,
        helperPath,
        noTabGroup: true,
      }),
    );
    const runtime = new Runtime(provider);
    t.after(async () => {
      await runtime.close();
    });

    const authorize = async () => {
      for (let attempt = 0; attempt < 120; attempt++) {
        const connect = browser
          .contexts()[0]
          .pages()
          .find((page) =>
            page
              .url()
              .startsWith('chrome-extension://mmlmfjhmonkocbjadbfplnigmagldckm/connect.html'),
          );
        if (connect) {
          const buttons = connect.getByRole('button', { name: 'Allow & select' });
          const exact = [];
          for (let i = 0; i < (await buttons.count()); i++) {
            const isOwned = await buttons
              .nth(i)
              .evaluate(
                (button, expectedURL) =>
                  button.parentElement?.classList.contains('tab-item') &&
                  button.parentElement.innerText.includes(expectedURL),
                ownedURL.href,
              );
            if (isOwned) exact.push(i);
          }
          if (exact.length !== 1)
            throw Error('Ambiguous Chrome extension approval target; refused');
          await buttons.nth(exact[0]).click({ timeout: 2500 });
          return;
        }
        await new Promise((resolve) => setTimeout(resolve, 150));
      }
      throw Error('Exact-tab Playwright consent UI not presented');
    };

    await activateChrome();
    const consent = authorize();
    const initial = runtime.execute('nodeRepl.write(await cua.browser.currentTab())', 70000);
    await consent;
    const first = await initial;
    assert.equal(first.isError, undefined, output(first));
    const selected = JSON.parse(output(first));
    assert.equal(selected.url, ownedURL.href);
    assert.equal(selected.source, 'foreground_chrome_ax');
    assert.equal(selected.authorized, true);

    const snapshot = await runtime.execute('nodeRepl.write(await cua.browser.snapshot())', 12000);
    assert.equal(snapshot.isError, undefined, output(snapshot));
    assert.match(output(snapshot), /Companion Tab Fixture/);
    const result = await runtime.execute(
      'await cua.browser.type("#name","hello from CUA");await cua.browser.click("#target");nodeRepl.write(await cua.browser.snapshot())',
      16000,
    );
    assert.equal(result.isError, undefined, output(result));
    assert.match(output(result), /hello from CUA/);
    assert.match(output(result), /CLICKED/);

    // Chrome's official extension grants access to the profile after consent.
    // Switching foreground to a second browser tab must NOT continue reading A.
    const tabB = await browser.contexts()[0].newPage();
    t.after(() => tabB.close().catch(() => {}));
    await tabB.goto(new URL('/tab-b', ownedURL.origin).href);
    await tabB.bringToFront();
    await activateChrome();
    const switched = await runtime.execute('nodeRepl.write(await cua.browser.currentTab())', 12000);
    assert.equal(switched.isError, undefined, output(switched));
    assert.equal(JSON.parse(output(switched)).url, new URL('/tab-b', ownedURL.origin).href);

    const tabA = browser
      .contexts()[0]
      .pages()
      .find((page) => page.url() === ownedURL.href);
    assert.ok(tabA);
    await tabA.bringToFront();
    await activateChrome();
    const back = await runtime.execute('nodeRepl.write(await cua.browser.currentTab())', 12000);
    assert.equal(back.isError, undefined, output(back));
    assert.equal(JSON.parse(output(back)).url, ownedURL.href);

    // A different Chrome process/profile must never be mistaken for this
    // authorized extension session, even when it displays the identical URL.
    const unrelatedChromePID = Number(process.env.COMPANION_TEST_OTHER_CHROME_PID);
    if (Number.isSafeInteger(unrelatedChromePID) && unrelatedChromePID > 0) {
      await run(
        '/usr/bin/swift',
        [process.env.COMPANION_TEST_ACTIVATE_SWIFT, String(unrelatedChromePID)],
        { timeout: 5000 },
      );
      const refused = await runtime.execute(
        'nodeRepl.write(await cua.browser.currentTab())',
        12000,
      );
      assert.equal(refused.isError, true);
      assert.match(output(refused), /another or unverified profile/);
      await activateChrome();
    }

    const timings = [];
    for (let i = 0; i < 10; i++) {
      const start = performance.now();
      const measured = await runtime.execute(
        'nodeRepl.write(await cua.browser.currentTab())',
        12000,
      );
      assert.equal(measured.isError, undefined, output(measured));
      timings.push(performance.now() - start);
    }
    timings.sort((a, b) => a - b);
    console.log(
      'E2E_FOREGROUND_TAB_TIMING',
      JSON.stringify({
        samples: timings.length,
        medianMs: +timings[4].toFixed(1),
        p95Ms: +timings[9].toFixed(1),
      }),
    );

    if (Number.isSafeInteger(unrelatedChromePID) && unrelatedChromePID > 0) {
      // Test actual invocation semantics: the original tab is captured while
      // Chrome A is focused, and CUA reads it after an unrelated Chrome
      // profile becomes foreground. The host (not JS) owns the snapshot.
      const launched = await run('/bin/ps', ['-p', String(chromePID), '-o', 'lstart='], {
        timeout: 2000,
      });
      const trusted = trustedInvocationSchema.parse({
        invocationID: '11111111-1111-4111-8111-111111111111',
        processID: chromePID,
        capturedAt: new Date().toISOString(),
        processLaunchedAt: new Date(launched.stdout.trim()).toISOString(),
        bundleID: 'com.google.Chrome',
        url: ownedURL.href,
      });
      const authority = new HostAuthority(async () => {});
      const lease = authority.begin('shortcut-fixture-turn', 120000, trusted);
      provider.bindTrustedInvocation(() => authority.currentBrowserInvocation());
      await run(
        '/usr/bin/swift',
        [process.env.COMPANION_TEST_ACTIVATE_SWIFT, String(unrelatedChromePID)],
        {
          timeout: 5000,
        },
      );
      const historical = await runtime.execute(
        'nodeRepl.write(await cua.browser.currentTab())',
        12000,
      );
      assert.equal(historical.isError, undefined, output(historical));
      assert.equal(JSON.parse(output(historical)).url, ownedURL.href);
      assert.equal(JSON.parse(output(historical)).source, 'shortcut_chrome_ax');
      await authority.end(lease.lease, 'stop');
      assert.equal(authority.currentBrowserInvocation(), undefined);
      const nowRefused = await runtime.execute(
        'nodeRepl.write(await cua.browser.currentTab())',
        12000,
      );
      assert.equal(nowRefused.isError, true, 'Revoked snapshot must not be reused');
      await activateChrome();
      const liveAgain = await runtime.execute(
        'nodeRepl.write(await cua.browser.currentTab())',
        12000,
      );
      assert.equal(liveAgain.isError, undefined, output(liveAgain));
      assert.equal(JSON.parse(output(liveAgain)).source, 'foreground_chrome_ax');
    }

    await tabA.evaluate(() => {
      const button = document.createElement('button');
      button.id = 'delayed-native-bridge';
      button.textContent = 'Delayed tool action';
      button.disabled = true;
      button.onclick = () => {
        document.body.dataset.delayedEffects = String(
          Number(document.body.dataset.delayedEffects || '0') + 1,
        );
      };
      document.body.dataset.delayedEffects = '0';
      document.body.append(button);
      window.setTimeout(() => {
        button.disabled = false;
      }, 2500);
    });
    const pending = runtime.execute('await cua.browser.click("#delayed-native-bridge")', 10000);
    await new Promise((resolve) => setTimeout(resolve, 220));
    await runtime.retire('stop');
    const retired = await pending;
    assert.equal(retired.isError, true, 'Stop must reject pending browser cell');
    await new Promise((resolve) => setTimeout(resolve, 2600));
    const effects = await tabA.evaluate(() => document.body.dataset.delayedEffects);
    assert.equal(effects, '0', 'No browser input may execute after worker retirement');
    assert.equal(tabA.isClosed(), false, 'Retiring the worker must not close the user Chrome tab');
  },
);
