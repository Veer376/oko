import assert from 'node:assert/strict';
import { execFile as rawExecFile } from 'node:child_process';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, isAbsolute, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import { promisify } from 'node:util';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';

const cli = process.env.COMPANION_TEST_WORKTREE_BROWSER_CLI;
const driver = process.env.COMPANION_TEST_WORKTREE_NATIVE_DRIVER;
const profile = process.env.COMPANION_TEST_PERSONAL_CHROME_PROFILE;
const runTag = process.env.COMPANION_TEST_PERSONAL_RUN_TAG ?? 'untagged';
const enabled = Boolean(
  cli &&
  driver &&
  isAbsolute(cli) &&
  isAbsolute(driver) &&
  profile &&
  /^[A-Za-z0-9_-]{1,48}$/.test(runTag) &&
  /^(?:Default|Profile [1-9][0-9]*)$/.test(profile),
);
const serverPath = join(dirname(fileURLToPath(import.meta.url)), '..', 'dist', 'server.js');
const execFile = promisify(rawExecFile);
const output = (result) =>
  result.content
    ?.filter((item) => item.type === 'text')
    .map((item) => item.text)
    .join('\n') ?? '';

test(
  'explicit user Chrome profile Playwright consent + browser REPL + independent effect',
  { skip: !enabled, timeout: 90000 },
  async (t) => {
    const home = mkdtempSync(join(tmpdir(), 'mvc-personal-browser-test-'));
    let clicks = 0;
    const fixture = createServer((request, response) => {
      if (request.url === '/clicked') {
        clicks++;
        response.end('ack');
        return;
      }
      response.setHeader('Content-Type', 'text/html; charset=utf-8');
      response.end(
        '<!doctype html><html><head><title>Playwright personal-profile CUA test ' +
          runTag +
          '</title></head>' +
          '<body><h1>Authorized personal-profile browser fixture</h1><input id="name">' +
          '<button id="action" onclick="fetch(\'/clicked\')">Test click</button></body></html>',
      );
    });
    fixture.listen(0, '127.0.0.1');
    await once(fixture, 'listening');
    const url = 'http://127.0.0.1:' + fixture.address().port + '/fixture';
    console.log('TASK_OWNED_PERSONAL_PROFILE_URL=' + url);
    // A new page in the already-running user Chrome. No existing tab is read.
    await execFile('/usr/bin/open', ['-a', '/Applications/Google Chrome.app', url]);
    const transport = new StdioClientTransport({
      command: process.execPath,
      args: [serverPath],
      cwd: dirname(serverPath),
      env: {
        HOME: process.env.HOME ?? '',
        PATH: process.env.PATH ?? '/usr/bin:/bin',
        TMPDIR: process.env.TMPDIR ?? '/tmp',
        LANG: process.env.LANG ?? 'en_US.UTF-8',
        COMPANION_CUA_UPSTREAM_EXECUTABLE: driver,
        COMPANION_CUA_SELECTED_APPS: '[]',
        COMPANION_CUA_HOME: home,
        COMPANION_CUA_FOREGROUND: 'deny',
        COMPANION_CUA_COORDINATES: 'deny',
        COMPANION_OFFICIAL_PLAYWRIGHT_CLI: cli,
        COMPANION_OFFICIAL_PLAYWRIGHT_MODE: 'extension',
        COMPANION_OFFICIAL_PLAYWRIGHT_PROFILE_DIR_NAME: profile,
        // No stored token. The official extension must visibly approve the tab.
      },
      stderr: 'pipe',
    });
    transport.stderr?.on('data', () => {});
    const client = new Client({ name: 'explicit-personal-profile-e2e', version: '1' });
    t.after(async () => {
      await client.close().catch(() => {});
      await new Promise((resolve) => fixture.close(resolve));
      rmSync(home, { recursive: true, force: true });
    });
    await client.connect(transport);
    const status = await client.callTool({ name: 'get_status', arguments: {} }, undefined, {
      timeout: 12000,
    });
    assert.match(
      JSON.stringify(status.structuredContent ?? output(status)),
      /official_playwright_extension/,
    );
    console.log('EXTENSION_CONNECTION_REQUESTED_FOR=' + url);
    const cell = async (code) => {
      const result = await client.callTool({ name: 'js', arguments: { code } }, undefined, {
        timeout: 70000,
        maxTotalTimeout: 70000,
      });
      assert.equal(result.isError, undefined, output(result));
      return output(result);
    };
    const listing = await cell('nodeRepl.write(await cua.browser.tabs({action:"list"}))');
    const matched = listing
      .split('\n')
      .filter((line) => line.startsWith('- ') && line.includes(url));
    assert.equal(matched.length, 1, 'Exactly one consent-approved tab should match this task');
    const index = Number(matched[0].match(/^- (\d+):/)?.[1]);
    assert.ok(Number.isInteger(index), 'The official extension must return a tab index');
    await cell('nodeRepl.write(await cua.browser.tabs({action:"select",index:' + index + '}))');
    const before = await cell('nodeRepl.write(await cua.browser.snapshot())');
    assert.match(before, /Authorized personal-profile browser fixture/);
    const typed = await cell(
      'await cua.browser.type("#name","personal profile connected");nodeRepl.write(await cua.browser.snapshot())',
    );
    assert.match(typed, /personal profile connected/);
    await cell('await cua.browser.click("#action")');
    for (let i = 0; i < 30 && clicks === 0; i++)
      await new Promise((resolve) => setTimeout(resolve, 30));
    assert.equal(clicks, 1, 'A server-side task-owned counter must prove exactly one click');
    const after = await cell('nodeRepl.write(await cua.browser.snapshot())');
    assert.match(after, /personal profile connected/);
    const stop = await client.callTool({ name: 'js_reset', arguments: {} }, undefined, {
      timeout: 12000,
    });
    assert.equal(stop.isError, undefined, output(stop));
    assert.equal(clicks, 1, 'Retirement must not replay the clicked action');
  },
);
