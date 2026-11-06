import { randomUUID } from 'node:crypto';
import { Server } from '@modelcontextprotocol/sdk/server/index.js';
import { CallToolRequestSchema, ListToolsRequestSchema } from '@modelcontextprotocol/sdk/types.js';

import {
  type DiagnosticJournal,
  hostDiagnosticCorrelation,
  diagnosticSpan,
  type DiagnosticEvent,
  type DiagnosticCorrelation,
} from './diagnostics/journal.js';
import type { DesktopLease, DesktopAdmission } from './lifecycle/desktop-lease.js';
import { HostAuthority } from './lifecycle/host-authority.js';
import { listMcpTools } from './mcp-tools.js';
import { toolSchemas, type NativeProvider } from './native/contract.js';
import { Runtime } from './runtime/runtime.js';
import { controlFailure, errorResult, ControlFailure } from './shared/control-error.js';

export function createServer(
  provider: NativeProvider,
  diagnostics?: DiagnosticJournal,
  options: {
    hostControlled?: boolean;
    hostCleanupTimeoutMs?: number;
    controlIdleTimeoutMs?: number;
    desktopLease?: DesktopLease;
    status?: () => Promise<unknown>;
    resetNativeIdentity?: () => void;
    validateConfiguration?: () => Promise<void>;
    defaultExecutionTimeoutMs?: number;
  } = {},
) {
  if (options.hostControlled && typeof provider.revoke !== 'function')
    throw new Error('Host-controlled native provider must acknowledge retirement');
  const defaultExecutionTimeoutMs = options.defaultExecutionTimeoutMs ?? 30000;
  if (
    !Number.isSafeInteger(defaultExecutionTimeoutMs) ||
    defaultExecutionTimeoutMs < 1 ||
    defaultExecutionTimeoutMs > 90000
  )
    throw new Error('Invalid default execution deadline');
  const runtime = new Runtime(provider, diagnostics);

  // Request ownership and desktop lease.
  type RequestOwner = {
    phase: 'admitting' | 'evaluating' | 'retiring' | 'cleanup_failed';
    kind: 'cell' | 'retirement';
    abort: AbortController;
    finished: Promise<void>;
    finish: () => void;
    retirement?: Promise<Awaited<ReturnType<Runtime['reset']>>>;
  };
  let owner: RequestOwner | undefined;
  let controller: DesktopAdmission | undefined;
  let idleTimer: NodeJS.Timeout | undefined;
  const idleMs = options.controlIdleTimeoutMs ?? 60000;
  if (!Number.isSafeInteger(idleMs) || idleMs < 1 || idleMs > 3600000)
    throw new Error('Invalid control idle deadline');

  const clearIdle = () => {
    if (idleTimer) clearTimeout(idleTimer);
    idleTimer = undefined;
  };
  const armIdle = () => {
    clearIdle();
    if (!options.hostControlled && controller && !owner && !connectionClosing) {
      idleTimer = setTimeout(() => {
        idleTimer = undefined;
        void retireOwned('control_idle').catch(() => {});
      }, idleMs);
      idleTimer.unref();
    }
  };

  let connectionClosing = false;
  function reserve(kind: RequestOwner['kind']): RequestOwner {
    if (connectionClosing && kind === 'cell')
      throw controlFailure(
        'execution_failed',
        'readiness',
        'Connection is retiring; no work admitted.',
        'reconnect',
      );
    if (owner)
      throw owner.phase === 'cleanup_failed'
        ? controlFailure(
            'cleanup_unconfirmed',
            'cleanup',
            'Prior request cleanup is unconfirmed. Reset or host retirement must confirm it before new input.',
            'reconnect',
            'not_dispatched',
            'unconfirmed',
            { kind: 'executing_request', pid: process.pid },
          )
        : controlFailure(
            'competing_client',
            'readiness',
            'This connection already owns an executing or retiring request. No second request was admitted.',
            'wait_for_owner',
            'not_dispatched',
            'not_required',
            { kind: 'executing_request', pid: process.pid },
          );
    clearIdle();
    let finish!: () => void;
    const finished = new Promise<void>((resolve) => {
      finish = resolve;
    });
    return (owner = {
      phase: kind === 'cell' ? 'admitting' : 'retiring',
      kind,
      abort: new AbortController(),
      finished,
      finish,
    });
  }

  const cleanupFailure = (error: unknown) =>
    error instanceof ControlFailure && error.issue.cleanup === 'unconfirmed'
      ? error
      : controlFailure(
          'cleanup_unconfirmed',
          'cleanup',
          'Exact request cleanup is unconfirmed; retry reset or host retirement without replaying input.',
          'reconnect',
          'unknown',
          'unconfirmed',
          { kind: 'executing_request', pid: process.pid },
        );

  /** One retirement barrier joins the owning request, including pending admission.
   * Host Stop can join an MCP reset without starting a second retirement. */
  function retireOwned(
    reason: DiagnosticEvent['reason'],
  ): Promise<Awaited<ReturnType<Runtime['reset']>>> {
    clearIdle();
    const current = owner ?? reserve('retirement');
    if (current.retirement) return current.retirement;
    current.phase = 'retiring';
    const reset = runtime.reset(reason);
    current.abort.abort();
    const retirement = (async () => {
      try {
        const value = await reset;
        if (current.kind === 'cell') await current.finished;
        await runtime.settle();
        options.resetNativeIdentity?.();
        await controller?.release();
        controller = undefined;
        if (owner === current) owner = undefined;
        return value;
      } catch (error) {
        current.phase = 'cleanup_failed';
        throw cleanupFailure(error);
      } finally {
        if (current.kind === 'retirement') current.finish();
      }
    })();
    current.retirement = retirement;
    void retirement.catch(() => {
      if (current.retirement === retirement) current.retirement = undefined;
    });
    return retirement;
  }

  const authority = options.hostControlled
    ? new HostAuthority(async (reason) => {
        await retireOwned(
          (
            {
              stop: 'host_stop',
              turn_end: 'host_turn_end',
              expired: 'host_expired',
              disconnect: 'host_disconnect',
            } as const
          )[reason],
        );
      }, options.hostCleanupTimeoutMs)
    : undefined;
  const exposedTools = listMcpTools(authority !== undefined);

  const server = new Server(
    { name: 'companion-computer-use', version: '0.1.0' },
    { capabilities: { tools: {} } },
  );
  server.setRequestHandler(ListToolsRequestSchema, async () => ({ tools: exposedTools }));

  server.setRequestHandler(CallToolRequestSchema, async (request, extra) => {
    const started = performance.now(),
      spanId = randomUUID();
    let correlation: DiagnosticCorrelation | undefined;
    let outcome: DiagnosticEvent['outcome'] = 'completed',
      issue: ReturnType<typeof errorResult>['structuredContent']['error'] | undefined;
    const mcpTool = request.params.name as DiagnosticEvent['mcpTool'];
    const record = (event: DiagnosticEvent) =>
      diagnostics?.record({ parentSpanId: spanId, ...event, ...correlation, mcpTool });

    let toolStarted = false;
    const startTool = () => {
      if (!toolStarted) {
        toolStarted = true;
        record({ event: 'tool_start', spanId, parentSpanId: undefined, phase: 'tool_call' });
      }
    };
    try {
      let args = request.params.arguments ?? {},
        authorize: (() => void) | undefined;

      // Status does not acquire the desktop or require a turn lease.
      if (request.params.name === 'get_status') {
        startTool();
        const status = {
          server: 'companion-computer-use',
          host: authority?.status() ?? { phase: 'standalone' },
          desktop: (await options.desktopLease?.status()) ?? { scope: 'connection_only' },
          request: { phase: owner?.phase ?? 'idle' },
          control: { owned: !!controller, idleTimeoutMs: options.hostControlled ? null : idleMs },
          configuration: (await options.status?.()) ?? {},
          ...(process.env.COMPANION_CUA_DIAGNOSTIC_CHECKPOINT === '1' && diagnostics
            ? { diagnostics: { runId: diagnostics.health().runId } }
            : {}),
        };
        return {
          content: [{ type: 'text', text: JSON.stringify(status) }],
          structuredContent: status,
        };
      }

      // Authorize before reserving or evaluating work.
      if (authority) {
        const { lease, ...payload } = args;
        authorize = () => authority.assert(lease);
        authorize();
        args = payload;
        // SDK 1.32.1 supplies original params._meta on extra, outside model-authored arguments.
        // A malformed envelope is ignored, never a reason to admit or deny input.
        correlation = hostDiagnosticCorrelation(extra._meta);
        if (request.params.name === 'release_control')
          throw new Error('Host-controlled turns retire through the host channel');
      }

      startTool();
      switch (request.params.name) {
        case 'js': {
          const input = toolSchemas.js.parse(args),
            current = reserve('cell');
          const signal = AbortSignal.any([extra.signal, current.abort.signal]);

          const admit = () => {
            authorize?.();
            if (
              connectionClosing ||
              signal.aborted ||
              current.phase === 'retiring' ||
              owner !== current
            )
              throw controlFailure(
                'execution_failed',
                'readiness',
                'Request retired before evaluation; no work replayed.',
                'reconnect',
              );
          };
          try {
            await diagnosticSpan(record, 'admission', async () => {
              if (!controller && options.desktopLease) {
                controller = await options.desktopLease.acquire();
                admit();
                try {
                  await options.validateConfiguration?.();
                  admit();
                } catch (error) {
                  await controller.release();
                  controller = undefined;
                  throw error;
                }
              }
              admit();
              admit();
              current.phase = 'evaluating';
            });

            const result = await runtime.execute(
              input.code,
              input.timeout_ms ?? defaultExecutionTimeoutMs,
              signal,
              authorize,
              { ...correlation, spanId },
            );
            outcome = result.structuredContent.outcome;
            issue = result.structuredContent.error;
            return result;
          } finally {
            try {
              if (controller) {
                if (signal.aborted && current.phase !== 'retiring') await runtime.reset();
                await runtime.settle();
                if (signal.aborted && current.phase !== 'retiring') {
                  options.resetNativeIdentity?.();
                  await controller.release();
                  controller = undefined;
                }
              }
            } catch (error) {
              current.phase = 'cleanup_failed';
              throw cleanupFailure(error);
            } finally {
              if (
                owner === current &&
                current.phase !== 'retiring' &&
                current.phase !== 'cleanup_failed'
              )
                owner = undefined;
              current.finish();
              armIdle();
            }
          }
        }
        case 'release_control': {
          toolSchemas.js_reset.parse(args);
          await retireOwned('close');
          return { content: [], structuredContent: { cleanup: 'confirmed', control: 'released' } };
        }
        case 'js_reset': {
          toolSchemas.js_reset.parse(args);
          const value = await retireOwned('reset');
          return { content: [{ type: 'text', text: JSON.stringify(value) }] };
        }
        default:
          throw new Error(`Unknown tool: ${request.params.name}`);
      }
    } catch (error) {
      const failure = errorResult(error);
      issue = failure.structuredContent.error;
      outcome = 'failed';
      return failure;
    } finally {
      startTool();
      record({
        event: 'tool_end',
        spanId,
        parentSpanId: undefined,
        phase: 'tool_call',
        outcome,
        elapsedMs: performance.now() - started,
        ...(issue
          ? {
              code: issue.code,
              failurePhase: issue.phase,
              correlationID: issue.correlationID,
              delivery: issue.delivery,
              cleanup: issue.cleanup,
            }
          : {}),
      });
      // Explicit opt-in P2 capture barrier after each status or JS terminal
      // event. Signed Companion only exposes JS, not get_status, so the
      // source-owned capture boundary must cover its admitted tool calls.
      // Failed checkpoints never turn a native operation into a success.
      if (
        (request.params.name === 'get_status' || request.params.name === 'js') &&
        process.env.COMPANION_CUA_DIAGNOSTIC_CHECKPOINT === '1'
      )
        await diagnostics?.checkpoint();
    }
  });

  // Transport closure and signals share one observed cleanup attempt. The
  // underlying Runtime retains ownership for an explicit later cleanup retry.
  let closing: Promise<void> | undefined;
  const closeRuntime = () => {
    if (closing) return closing;
    connectionClosing = true;
    const priorExitCode = process.exitCode;
    // A pending Promise alone cannot keep Node alive. Pending native cleanup
    // must never become a successful natural exit if no handles remain.
    process.exitCode = 1;
    closing = (async () => {
      try {
        const hostReceipt = await authority?.disconnect();
        if (!authority) await retireOwned('close');
        await runtime.close();
        if (hostReceipt && hostReceipt.cleanup !== 'confirmed')
          throw new Error('Host retirement unconfirmed');
        process.exitCode = priorExitCode ?? 0;
      } catch {
        const message = 'Native cleanup unconfirmed during shutdown; effects may remain unknown';
        process.stderr.write(message + '\n');
        process.exitCode = 1;
        throw new Error(message);
      }
    })();
    return closing;
  };

  server.onclose = () => void closeRuntime().catch(() => {});
  return { server, runtime, closeRuntime, authority };
}
