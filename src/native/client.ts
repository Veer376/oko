import { randomUUID } from 'node:crypto';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import {
  StdioClientTransport,
  type StdioServerParameters,
} from '@modelcontextprotocol/sdk/client/stdio.js';
import {
  CallToolResultSchema,
  ListToolsResultSchema,
  type CallToolResult,
} from '@modelcontextprotocol/sdk/types.js';
import { NoDispatchError } from './contract.js';
import { controlFailure } from '../shared/control-error.js';

export interface UpstreamClientOptions {
  command: string;
  args?: string[];
  env?: Record<string, string>;
  cwd?: string;
  requestTimeoutMs?: number;
  cleanupTimeoutMs?: number;
}

const record = (value: unknown): Record<string, unknown> | undefined =>
  value && typeof value === 'object' && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : undefined;
/** Structured lifecycle receipts are required; text alone is not cleanup proof. */
export function upstreamData(result: CallToolResult): Record<string, unknown> | undefined {
  const structured = record(result.structuredContent);
  if (structured) return structured;
  for (const item of result.content)
    if (item.type === 'text') {
      try {
        const parsed = record(JSON.parse(item.text));
        if (parsed) return parsed;
      } catch {
        /* ordinary text */
      }
    }
}

/** One owned stdio proxy and one session generation. CuaDriver 0.38 serializes
 * this ingress: end_session queues behind an admitted call. Local revocation
 * fences future dispatch immediately; acknowledgement waits for drain/end.
 * The shared CuaDriver daemon is never stopped by this client. */
export class UpstreamClient {
  private readonly client = new Client({ name: 'companion-computer-use', version: '0.1.0' });
  private readonly transport: StdioClientTransport;
  private readonly requestTimeoutMs: number;
  private readonly cleanupTimeoutMs: number;
  private readonly identity = randomUUID();
  private epoch = 0;
  private label = `companion-${this.identity}-0`;
  private starting?: Promise<void>;
  private connected = false;
  private toolNames?: ReadonlySet<string>;
  private sessionStarted = false;
  private sessionAttempted = false;
  private fenced = false;
  private broken = false;
  private closing = false;
  private closed = false;
  private retirement?: Promise<void>;
  private pending = new Set<Promise<CallToolResult>>();
  private drained = new Set<() => void>();

  constructor(options: UpstreamClientOptions) {
    this.requestTimeoutMs = options.requestTimeoutMs ?? 120_000;
    this.cleanupTimeoutMs = options.cleanupTimeoutMs ?? 10_000;
    if (
      !Number.isSafeInteger(this.requestTimeoutMs) ||
      this.requestTimeoutMs < 1 ||
      !Number.isSafeInteger(this.cleanupTimeoutMs) ||
      this.cleanupTimeoutMs < 1
    )
      throw new Error('Upstream timeouts must be positive integers');
    const parameters: StdioServerParameters = {
      command: options.command,
      args: options.args ?? ['mcp'],
      cwd: options.cwd,
      env: {
        ...options.env,
        DO_NOT_TRACK: '1',
        CUA_DRIVER_RS_TELEMETRY_ENABLED: '0',
        CUA_DRIVER_RS_UPDATE_CHECK: 'false',
      },
      stderr: 'pipe',
      maxBufferSize: 16 * 1024 * 1024,
    };
    this.transport = new StdioClientTransport(parameters);
    // Vendor diagnostics may contain profile paths or target content. They are
    // drained, not forwarded into MCP stdout or ordinary diagnostics.
    this.transport.stderr?.on('data', () => {});
    this.client.onerror = () => {};
    this.client.onclose = () => {
      this.connected = false;
      if (!this.closed) {
        this.broken = true;
        this.fenced = true;
      }
    };
  }

  hasTool(name: string): boolean {
    return this.toolNames?.has(name) === true;
  }

  get generation(): number {
    return this.epoch;
  }
  get session(): string {
    return this.label;
  }
  get pid(): number | null {
    return this.transport.pid;
  }

  private async raw(
    tool: string,
    args: Record<string, unknown>,
    timeout = this.requestTimeoutMs,
  ): Promise<CallToolResult> {
    return (await this.client.request(
      { method: 'tools/call', params: { name: tool, arguments: args } },
      CallToolResultSchema,
      { timeout },
    )) as CallToolResult;
  }
  private async ready(): Promise<void> {
    if (this.starting) return this.starting;
    if (this.connected && this.sessionStarted) return;
    if (this.broken)
      throw controlFailure(
        'transport_failure',
        'transport',
        'Cua connection was lost; its old session cleanup is unconfirmed.',
        'inspect_native_retirement',
        'unknown',
        'unconfirmed',
      );
    this.starting = (async () => {
      if (!this.connected) {
        await this.client.connect(this.transport, { timeout: this.requestTimeoutMs });
        this.connected = true;
        const info = this.client.getServerVersion();
        if (info?.name !== 'cua-driver') {
          this.broken = true;
          throw new Error('Configured MCP server is not CuaDriver');
        }
      }
      if (!this.toolNames) {
        const names = new Set<string>(),
          cursors = new Set<string>();
        let cursor: string | undefined;
        do {
          const page = await this.client.request(
            { method: 'tools/list', params: cursor ? { cursor } : {} },
            ListToolsResultSchema,
            { timeout: this.requestTimeoutMs },
          );
          for (const tool of page.tools) names.add(tool.name);
          cursor = page.nextCursor;
          if (cursor) {
            if (cursors.has(cursor) || cursors.size >= 32)
              throw new NoDispatchError(
                'CuaDriver tool catalog pagination did not terminate; no session or input started',
              );
            cursors.add(cursor);
          }
        } while (cursor && !this.fenced && !this.closing && !this.closed);
        if (!this.fenced && !this.closing && !this.closed) this.toolNames = names;
      }
      if (this.fenced || this.closing || this.closed) return;
      this.sessionAttempted = true;
      const result = await this.raw('start_session', { session: this.label });
      if (result.isError || upstreamData(result)?.active !== true)
        throw new Error('CuaDriver did not acknowledge an active session');
      this.sessionStarted = true;
    })()
      .catch((error) => {
        this.fenced = true;
        throw error;
      })
      .finally(() => {
        this.starting = undefined;
      });
    return this.starting;
  }

  async call(
    tool: string,
    args: Record<string, unknown> = {},
    signal?: AbortSignal,
  ): Promise<CallToolResult> {
    if (this.closed || this.closing || this.fenced || this.retirement || signal?.aborted)
      throw new NoDispatchError('Cua session is retired or cleanup is unconfirmed; no input sent');
    if (
      ['start_session', 'end_session'].includes(tool) ||
      Object.keys(args).some((key) => key === 'session' || key.startsWith('_'))
    )
      throw new NoDispatchError('Upstream session identity is owned by Companion; no input sent');
    const generation = this.epoch,
      label = this.label;
    const operation = (async () => {
      await this.ready();
      if (
        this.fenced ||
        this.closing ||
        this.closed ||
        signal?.aborted ||
        generation !== this.epoch
      )
        throw new NoDispatchError('Cua session retired before dispatch; no input sent');
      let result: CallToolResult;
      try {
        result = await this.raw(tool, { ...args, session: label });
      } catch {
        this.fenced = true;
        throw controlFailure(
          'transport_failure',
          'transport',
          'Cua request lost its response; input effects may be unknown. Exact cleanup is required before reuse.',
          'inspect_native_retirement',
          'unknown',
          'unconfirmed',
        );
      }
      if (this.fenced || signal?.aborted || generation !== this.epoch)
        throw controlFailure(
          'execution_failed',
          'dispatch',
          'Cua response arrived after retirement; dispatched effects may be unknown.',
          'fresh_observation',
          'unknown',
          'pending',
        );
      return result;
    })();
    this.pending.add(operation);
    const abort = () => {
      void this.revoke().catch(() => {
        /* exact cleanup remains fenced for retry */
      });
    };
    signal?.addEventListener('abort', abort, { once: true });
    try {
      return await operation;
    } finally {
      signal?.removeEventListener('abort', abort);
      this.pending.delete(operation);
      if (!this.pending.size) {
        for (const resolve of this.drained) resolve();
        this.drained.clear();
      }
    }
  }

  private async waitForDrain(deadline: number): Promise<void> {
    if (!this.pending.size) return;
    let listener: (() => void) | undefined, timer: NodeJS.Timeout | undefined;
    try {
      await Promise.race([
        new Promise<void>((resolve) => {
          listener = resolve;
          this.drained.add(resolve);
        }),
        new Promise<never>((_, reject) => {
          timer = setTimeout(
            () => reject(new Error('Cua calls remain pending')),
            Math.max(1, deadline - Date.now()),
          );
        }),
      ]);
    } finally {
      if (listener) this.drained.delete(listener);
      if (timer) clearTimeout(timer);
    }
  }

  /** Queue end immediately while retaining the action's response tracking.
   * A serial upstream proxy may finish the admitted action before receiving
   * end_session. Never report retirement before its final inactive receipt. */
  revoke(): Promise<void> {
    this.fenced = true;
    if (this.retirement) return this.retirement;
    const label = this.label,
      deadline = Date.now() + this.cleanupTimeoutMs;
    const cleanup = (async () => {
      try {
        if (this.starting) {
          let timer: NodeJS.Timeout | undefined;
          try {
            await Promise.race([
              this.starting,
              new Promise<never>((_, reject) => {
                timer = setTimeout(
                  () => reject(new Error('Cua startup remains pending')),
                  Math.max(1, deadline - Date.now()),
                );
              }),
            ]);
          } finally {
            if (timer) clearTimeout(timer);
          }
        }
        if (!this.sessionAttempted) {
          await this.waitForDrain(deadline);
        } else {
          if (!this.connected || this.broken) throw new Error('Cua session transport unavailable');
          const remaining = () => Math.max(1, deadline - Date.now());
          const first = await this.raw('end_session', { session: label }, remaining());
          const firstData = upstreamData(first);
          if (first.isError && firstData?.code !== 'session_cleanup_pending')
            throw new Error('Cua session cleanup failed');
          await this.waitForDrain(deadline);
          const final = first.isError
            ? await this.raw('end_session', { session: label }, remaining())
            : first;
          if (final.isError || upstreamData(final)?.active !== false)
            throw new Error('Cua session cleanup was not confirmed');
        }
        this.sessionStarted = false;
        this.sessionAttempted = false;
        ++this.epoch;
        this.label = `companion-${this.identity}-${this.epoch}`;
        this.fenced = this.closing || this.closed || this.broken;
      } catch {
        throw controlFailure(
          'cleanup_unconfirmed',
          'cleanup',
          'Cua session cleanup is unconfirmed. Retry exact cleanup without replaying input.',
          'inspect_native_retirement',
          'unknown',
          'unconfirmed',
        );
      }
    })();
    this.retirement = cleanup;
    void cleanup
      .finally(() => {
        if (this.retirement === cleanup) this.retirement = undefined;
      })
      .catch(() => {});
    return cleanup;
  }

  async close(): Promise<void> {
    if (this.closed) return;
    this.closing = true;
    await this.revoke();
    this.closed = true;
    await this.client.close();
  }
}
