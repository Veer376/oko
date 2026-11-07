import { MAX_CODE_BYTES, MAX_EXECUTION_MS } from './shared/resource-limits.js';

const tools = [
  {
    name: 'get_status',
    description:
      'Read connection, desktop ownership and configured capabilities without input or captured content.',
    inputSchema: { type: 'object', additionalProperties: false, properties: {} },
  },
  {
    name: 'js',
    description: `Execute JavaScript with persistent bindings and top-level await. The first call acquires exclusive control across cells; standalone clients must call release_control when finished. Idle standalone control expires after 60 seconds without a pending call; expiry clears bindings. A busy refusal is not queued or replayed. Run await cua.rewriteDocumentation() for the installed API. Observe before input and never replay uncertain effects.`,
    inputSchema: {
      type: 'object',
      additionalProperties: false,
      properties: {
        code: { type: 'string', maxLength: MAX_CODE_BYTES },
        title: { type: 'string', minLength: 1, maxLength: 80 },
        timeout_ms: { type: 'integer', minimum: 1, maximum: MAX_EXECUTION_MS },
      },
      required: ['code'],
    },
  },
  {
    name: 'release_control',
    description:
      'Finish this standalone control session: retire native work, clear bindings, and release exclusive desktop control after confirmed cleanup. Call when finished so another connected client can act. The MCP connection remains open.',
    inputSchema: { type: 'object', additionalProperties: false, properties: {} },
  },
  {
    name: 'js_reset',
    description:
      'Reset the JavaScript kernel, clear bindings and release desktop control after confirmed cleanup. Already-dispatched native work may remain unknown; never replay it.',
    inputSchema: { type: 'object', additionalProperties: false, properties: {} },
  },
];

export function listMcpTools(hostControlled: boolean) {
  return hostControlled
    ? tools
        .filter((tool) => tool.name !== 'release_control')
        .map((tool) =>
          tool.name === 'get_status'
            ? tool
            : {
                ...tool,
                description:
                  tool.description +
                  ' Host-controlled mode: include the current host-issued lease with each call. The host alone grants/retires turns.',
                inputSchema: {
                  ...tool.inputSchema,
                  properties: {
                    ...tool.inputSchema.properties,
                    lease: { type: 'string', pattern: '^[A-Za-z0-9_-]{43}$' },
                  },
                  required: [...(tool.inputSchema.required ?? []), 'lease'],
                },
              },
        )
    : tools;
}
