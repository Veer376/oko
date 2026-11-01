import { appendFileSync } from 'node:fs';
import { Server } from '@modelcontextprotocol/sdk/server/index.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { CallToolRequestSchema, ListToolsRequestSchema } from '@modelcontextprotocol/sdk/types.js';

const [mode, journal] = process.argv.slice(2);
const server = new Server(
  { name: mode === 'wrong-server' ? 'other-server' : 'cua-driver', version: '0.38.0' },
  { capabilities: { tools: {} } },
);
const log = (event, extra = {}) =>
  appendFileSync(journal, JSON.stringify({ event, ...extra }) + '\n');
const sessions = new Map();
let ends = 0;
const answer = (data, isError = false) => ({
  content: [{ type: 'text', text: JSON.stringify(data) }],
  structuredContent: data,
  ...(isError ? { isError: true } : {}),
});
async function handle(request) {
  const tool = request.params.name,
    args = request.params.arguments ?? {},
    session = args.session;
  log('request', { tool, session });
  if (tool === 'start_session') {
    sessions.set(session, { pending: 0, ending: false });
    return answer({ active: true, session });
  }
  if (tool === 'end_session') {
    ends++;
    const state = sessions.get(session);
    if (state) state.ending = true;
    if (mode === 'cleanup-partial' && ends === 1)
      return answer({ code: 'session_cleanup_partial', cleanup_complete: false }, true);
    if (state?.pending)
      return answer(
        { code: 'session_cleanup_pending', cleanup_complete: false, cleanup_in_progress: true },
        true,
      );
    sessions.delete(session);
    log('ended', { session });
    return answer({ active: false, session });
  }
  if (tool === 'crash') {
    log('crash');
    process.exit(9);
  }
  if (tool === 'slow') {
    const state = sessions.get(session);
    state.pending++;
    await new Promise((resolve) =>
      setTimeout(resolve, mode === 'late' ? 300 : mode === 'serial' ? 140 : 70),
    );
    state.pending--;
    log('action_reply', { session, ending: state.ending });
    return answer({ delivered: true, session });
  }
  if (tool === 'error') return answer({ code: 'invalid_target' }, true);
  return answer({ tool, session, value: args.value ?? null });
}
server.setRequestHandler(ListToolsRequestSchema, async (request) => {
  log('catalog', { cursor: request.params?.cursor });
  if (mode === 'catalog-slow') await new Promise((r) => setTimeout(r, 70));
  if (mode === 'catalog-cycle') return { tools: [], nextCursor: 'again' };
  if (mode === 'catalog-paged' && !request.params?.cursor)
    return { tools: [{ name: 'echo', inputSchema: { type: 'object' } }], nextCursor: 'second' };
  return {
    tools: [
      { name: 'echo', inputSchema: { type: 'object' } },
      ...(['selection', 'catalog-paged'].includes(mode)
        ? [{ name: 'select_text', inputSchema: { type: 'object' } }]
        : []),
    ],
  };
});
let lane = Promise.resolve();
server.setRequestHandler(CallToolRequestSchema, (request) => {
  if (mode !== 'serial') return handle(request);
  log('received', { tool: request.params.name });
  const operation = lane.then(() => handle(request));
  lane = operation.catch(() => {});
  return operation;
});
await server.connect(new StdioServerTransport());
process.stdin.on('end', () => process.exit(0));
log('started');
