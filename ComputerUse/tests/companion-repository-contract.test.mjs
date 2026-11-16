import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const repository = fileURLToPath(new URL('../../', import.meta.url));
const source = (relative) => readFile(join(repository, relative), 'utf8');

test('Companion exposes the same native MCP tool contract as its in-repo Computer Use service', async () => {
  const [bridge, server, catalog] = await Promise.all([
    source('Sources/ComputerControl/ComputerUseBridge.swift'),
    source('ComputerUse/src/mcp-session.ts'),
    source('ComputerUse/src/mcp-tools.ts'),
  ]);

  assert.match(bridge, /CodexDynamicTool\(name: "cua_repl_js"/);
  assert.match(bridge, /CodexDynamicTool\(name: "cua_repl_js_reset"/);
  assert.match(bridge, /executeTool\("js"/);
  assert.match(bridge, /executeTool\("js_reset"/);
  assert.match(server, /name: 'companion-computer-use'/);
  for (const tool of ['js', 'js_reset', 'get_status', 'release_control']) {
    assert.match(catalog, new RegExp(`name: '${tool}'`));
  }
});

test('Companion diagnostics refer to the in-repository backend rather than the retired sibling path', async () => {
  const timeline = await source('scripts/computer-use-timeline.py');
  assert.match(timeline, /BACKEND\s*=\s*ROOT\s*\/\s*['"]ComputerUse['"]/);
  assert.doesNotMatch(timeline, /ROOT\.parent \/ 'companion-computer-use'/);
});

test('the emitted package reference documents exactly the callable bound facade', async (t) => {
  const { Runtime } = await import('../dist/runtime/runtime.js');
  const runtime = new Runtime({
    async call(method) {
      assert.equal(method, 'get_app', 'reading the reference or binding must not capture');
      return { handle: 'fixture', pid: 1, windowId: 2, title: 'Fixture', capabilities: {} };
    },
  });
  t.after(() => runtime.close());
  const result = await runtime.execute(
    'const app=await cua.getApp("Fixture");await cua.rewriteDocumentation();nodeRepl.write(Object.keys(app).filter(k=>typeof app[k]==="function"));nodeRepl.write(Object.keys(cua).filter(k=>typeof cua[k]==="function"))',
  );
  assert.equal(result.isError, undefined);
  const [reference, bound, global] = result.content.map((part) => part.text);
  for (const [prefix, list] of [
    ['app', bound],
    ['cua', global],
  ]) {
    const signatures = [...reference.matchAll(new RegExp('^' + prefix + '\\.(\\w+)\\(', 'gm'))].map(
      (m) => m[1],
    );
    assert.deepEqual([...new Set(signatures)].sort(), JSON.parse(list).sort());
  }
  const skill = await source('ComputerUse/skills/computer-use/SKILL.md');
  for (const name of [
    'getAXState',
    'getScreenshot',
    'getAXStateAndScreenshot',
    'rewriteDocumentation',
  ])
    assert.ok(skill.includes(name + '()') && reference.includes(name + '('), name);
});
