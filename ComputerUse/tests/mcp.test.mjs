import test from 'node:test';
import assert from 'node:assert/strict';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { InMemoryTransport } from '@modelcontextprotocol/sdk/inMemory.js';
import { createServer } from '../dist/server.js';

test('MCP initialize/list/call/reset and native ImageContent roundtrip', async (t) => {
  const calls = [];
  const { server, runtime } = createServer({
    async call(method, args) {
      calls.push({ method, args });
      if (method === 'list_apps') return [{ id: 'fixture' }];
      if (method === 'get_app') return { handle: 'bound', pid: 9, windowId: 11, capabilities: {} };
      if (method === 'get_app_state')
        return {
          state: { tree_markdown: 'fixture state' },
          screenshotBytes: [137, 80, 78, 71, 13, 10, 26, 10],
        };
    },
  });
  const [clientTransport, serverTransport] = InMemoryTransport.createLinkedPair();
  const client = new Client({ name: 'contract-test', version: '1.0.0' }, { capabilities: {} });
  await server.connect(serverTransport);
  await client.connect(clientTransport);
  t.after(async () => {
    await client.close();
    await runtime.close();
  });
  const list = await client.listTools();
  assert.deepEqual(
    list.tools.map((tool) => tool.name),
    ['get_status', 'js', 'release_control', 'js_reset'],
  );
  const removed = await client.callTool({
    name: 'js_add_node_module_dir',
    arguments: { path: '/unused/node_modules' },
  });
  assert.equal(removed.isError, true);
  assert.equal(calls.length, 0);

  const response = await client.callTool({
    name: 'js',
    arguments: {
      code: 'let app=await cua.getApp("fixture");await app.getScreenshot();nodeRepl.write("ready")',
    },
  });
  assert.equal(response.isError, undefined);
  assert.equal(response.content.find((item) => item.type === 'image').mimeType, 'image/png');
  assert.equal(response.structuredContent.outcome, 'completed');
  assert.equal(calls.length, 2);
  assert.equal(
    (await client.callTool({ name: 'js', arguments: { code: '1', bogus: 1 } })).isError,
    true,
  );

  await client.callTool({ name: 'js_reset', arguments: {} });
  const state = await client.callTool({
    name: 'js',
    arguments: { code: 'nodeRepl.write(typeof app)' },
  });
  assert.equal(state.content[0].text, 'undefined');
});
test('MCP cancellation fences delayed native dispatch', async (t) => {
  const calls = [];
  const { server, runtime } = createServer({
    async call(method) {
      calls.push(method);
      return [];
    },
  });
  const [clientTransport, serverTransport] = InMemoryTransport.createLinkedPair();
  const client = new Client({ name: 'cancel-test', version: '1.0.0' }, { capabilities: {} });
  await server.connect(serverTransport);
  await client.connect(clientTransport);
  t.after(async () => {
    await client.close();
    await runtime.close();
  });
  const controller = new AbortController();
  const running = client.callTool(
    {
      name: 'js',
      arguments: { code: 'await new Promise(r=>setTimeout(r,200));await cua.listApps()' },
    },
    undefined,
    { signal: controller.signal },
  );
  setTimeout(() => controller.abort(), 60);
  await assert.rejects(running);
  await new Promise((resolve) => setTimeout(resolve, 250));
  assert.equal(calls.length, 0);
});
