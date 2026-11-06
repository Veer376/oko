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
