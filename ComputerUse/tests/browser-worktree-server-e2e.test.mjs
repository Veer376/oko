import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, isAbsolute, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';

const cli = process.env.COMPANION_TEST_WORKTREE_BROWSER_CLI;
const driver = process.env.COMPANION_TEST_WORKTREE_NATIVE_DRIVER;
const enabled = Boolean(cli && driver && isAbsolute(cli) && isAbsolute(driver));
const distServer = join(dirname(fileURLToPath(import.meta.url)), '..', 'dist', 'server.js');
const output = (result) =>
  result.content
    ?.filter((entry) => entry.type === 'text')
    .map((entry) => entry.text)
    .join('\n') ?? '';

test(
  'worktree MCP CUA REPL drives isolated browser end-to-end with independent effect oracle',
  { skip: !enabled, timeout: 60000 },
  async (t) => {
    const home = mkdtempSync(join(tmpdir(), 'mvc-worktree-browser-e2e-'));
    const effects = { clicks: 0 };
    const fixture = createServer((request, response) => {
      if (request.url === '/clicked') {
        effects.clicks++;
        response.end('recorded');
        return;
      }
      response.setHeader('Content-Type', 'text/html; charset=utf-8');
      response.end(
        '<!doctype html><html><head><title>Worktree browser fixture</title></head>' +
          '<body><h1>Browser integration fixture</h1><input id="name">' +
          '<button id="action" onclick="fetch(\'/clicked\')">Click me</button></body></html>',
      );
    });
    fixture.listen(0, '127.0.0.1');
    await once(fixture, 'listening');
    const url = 'http://127.0.0.1:' + fixture.address().port + '/fixture';
    const transport = new StdioClientTransport({
      command: process.execPath,
      args: [distServer],
      cwd: dirname(distServer),
      env: {
        HOME: process.env.HOME ?? '',
        PATH: process.env.PATH ?? '/usr/bin:/bin',
        TMPDIR: process.env.TMPDIR ?? '/tmp',
        LANG: process.env.LANG ?? 'en_US.UTF-8',
        COMPANION_CUA_UPSTREAM_EXECUTABLE: driver,
        COMPANION_CUA_HOME: home,
        COMPANION_CUA_SELECTED_APPS: '[]',
        COMPANION_CUA_FOREGROUND: 'deny',
        COMPANION_CUA_COORDINATES: 'deny',
        COMPANION_OFFICIAL_PLAYWRIGHT_CLI: cli,
        COMPANION_OFFICIAL_PLAYWRIGHT_MODE: 'isolated',
      },
      stderr: 'pipe',
    });
    transport.stderr?.on('data', () => {});
    const client = new Client({ name: 'worktree-browser-e2e', version: '1' });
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
      /official_playwright_isolated/,
    );

    const cell = async (code) => {
      const result = await client.callTool({ name: 'js', arguments: { code } }, undefined, {
        timeout: 45000,
        maxTotalTimeout: 45000,
      });
      assert.equal(result.isError, undefined, output(result));
      return output(result);
    };
    const opened = await cell(
      'nodeRepl.write(await cua.browser.tabs({action:"new",url:' + JSON.stringify(url) + '}))',
    );
    assert.match(opened, /Worktree browser fixture/);
    const snapshot = await cell('nodeRepl.write(await cua.browser.snapshot())');
    assert.match(snapshot, /Browser integration fixture/);
    const typed = await cell(
      'await cua.browser.type("#name","worktree browser");nodeRepl.write(await cua.browser.snapshot())',
    );
    assert.match(typed, /worktree browser/);
    await cell('await cua.browser.click("#action")');
    for (let i = 0; i < 30 && !effects.clicks; i++)
      await new Promise((resolve) => setTimeout(resolve, 30));
    assert.equal(effects.clicks, 1, 'The fixture must independently confirm exactly one click');

    const after = await cell('nodeRepl.write(await cua.browser.snapshot())');
    assert.match(after, /Browser integration fixture/);
    assert.match(after, /worktree browser/);
    const reset = await client.callTool({ name: 'js_reset', arguments: {} }, undefined, {
      timeout: 15000,
    });
    assert.equal(reset.isError, undefined, output(reset));
    const reopened = await cell(
      'nodeRepl.write(await cua.browser.tabs({action:"new",url:' + JSON.stringify(url) + '}))',
    );
    assert.match(reopened, /Worktree browser fixture/);
    assert.equal(effects.clicks, 1, 'Reset/reopen must not replay a previous click');
  },
);
