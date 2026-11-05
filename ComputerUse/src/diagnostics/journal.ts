import { errorCodes, failurePhases, cleanupStates } from '../shared/control-error.js';
import { constants } from 'node:fs';
import {
  open,
  mkdir,
  lstat,
  readdir,
  readFile,
  rename,
  unlink,
  rm,
  type FileHandle,
} from 'node:fs/promises';
import { createHash, randomUUID } from 'node:crypto';
import { join } from 'node:path';
import { methodNames, type NativeMethod } from '../native/contract.js';
import { normalizeFailureOrigin, type FailureOrigin } from '../shared/failure-origin.js';

const events = [
  'browser_dispatch',
  'span_start',
  'span_end',
  'tool_start',
  'tool_end',
  'execution_start',
  'execution_end',
  'native_start',
  'native_end',
  'native_receipt',
  'native_step',
  'recovery',
  'revoke',
  'cleanup',
] as const;
const tools = [
  'list_apps',
  'list_windows',
  'get_window_state',
  'click',
  'double_click',
  'right_click',
  'drag',
  'scroll',
  'type_text',
  'press_key',
  'hotkey',
  'set_value',
  'select_text',
  'native_paste',
  'bring_to_front',
  'launch_app',
  'invoke_menu',
  'end_session',
  'close_window',
  'browser_prepare',
  'get_browser_state',
  'browser_click',
  'browser_key',
  'browser_navigate',
  'browser_pointer',
  'browser_type',
] as const;
const reasons = [
  'provider_error',
  'no_dispatch',
  'cancelled',
  'timeout',
  'worker_exit',
  'reset',
  'close',
  'cleanup_failed',
  'cleanup_confirmed',
  'invalid_output',
  'pending_work',
  'worker_timeout',
  'startup_error',
  'evaluation_error',
  'host_stop',
  'host_turn_end',
  'host_expired',
  'host_disconnect',
  'control_idle',
] as const;
const decisions = [
  'ineligible_target',
  'identity_unavailable',
  'snapshot_changed',
  'window_changed',
  'incomplete_snapshot',
  'ambiguous_identifier',
  'identity_changed',
  'current_target_unavailable',
  'rebound',
] as const;
const fields = [
  'role',
  'subrole',
  'roleDescription',
  'title',
  'description',
  'value',
  'valueDescription',
  'help',
  'identifier',
  'url',
  'placeholderValue',
] as const;
const phases = [
  'tool_call',
  'admission',
  'evaluator_startup',
  'extension_worker_startup',
  'browser_preflight',
  'browser_credentials',
  'browser_factory',
  'cdp_readiness',
  'browser_operation',
  'browser_readiness',
  'browser_permission',
  'target_resolution',
  'document_validation',
  'snapshot',
  'locator_resolution',
  'locator_action',
  'navigation',
  'pointer_preparation',
  'browser_cleanup',
  'response',
] as const;
const browserOperations = [
  'openclaw',
  'list',
  'select',
  'tabs',
  'new',
  'bind',
  'claim',
  'snapshot',
  'screenshot',
  'url',
  'title',
  'close',
  'goto',
  'back',
  'forward',
  'reload',
  'locator',
  'upstream',
  'acquire',
  'frames',
  'frame_snapshot',
  'dialog',
  'dialog_handle',
  'downloads',
  'popups',
] as const;
const browserActions = [
  'screenshot',
  'hover',
  'drag',
  'scroll',
  'scrollIntoView',
  'snapshot',
  'type',
  'select',
  'dialogs',
  'dialog',
  'download',
  'upload',
  'click',
  'fill',
  'press',
  'count',
  'innerText',
  'textContent',
  'allTextContents',
  'getAttribute',
  'isVisible',
  'isEnabled',
  'check',
  'uncheck',
  'setInputFiles',
] as const;
const enums = {
  browserBackend: ['paired', 'openclaw-api'],
  code: errorCodes,
  failurePhase: failurePhases,
  cleanup: cleanupStates,
  event: events,
  method: [...methodNames, 'browser'],
  tool: tools,
  reason: reasons,
  decision: decisions,
  outcome: ['completed', 'refused', 'unknown', 'failed'],
  requestedDelivery: ['background', 'foreground', 'unspecified'],
  actualDelivery: ['background', 'foreground', 'not_applicable', 'unknown'],
  route: [
    'accessibility',
    'synthetic_events',
    'global_input',
    'system_api',
    'dom',
    'trusted_input',
  ],
  effect: ['confirmed', 'partial', 'unverifiable', 'suspected_noop', 'refused'],
  phase: phases,
  browserOperation: browserOperations,
  browserAction: browserActions,
  connectionState: ['cold', 'warm', 'reused', 'not_required'],
  processRole: ['server', 'extension_worker'],
  delivery: ['not_dispatched', 'dispatched', 'unknown'],
  mcpTool: ['js', 'js_reset', 'js_add_node_module_dir', 'release_control', 'get_status'],
} as const;
export interface DiagnosticCorrelation {
  hostRunID: string;
  toolCallID: string;
  interactionID?: string;
  submissionID?: string;
}
export interface DiagnosticTrace extends Partial<DiagnosticCorrelation> {
  spanId?: string;
  parentSpanId?: string;
}
export interface DiagnosticEvent extends DiagnosticTrace {
  failureOrigin?: FailureOrigin;
  browserBackend?: 'paired' | 'openclaw-api';
  browserRelease?: string;
  serviceEpoch?: string;
  phase?: (typeof phases)[number];
  browserOperation?: (typeof browserOperations)[number];
  browserAction?: (typeof browserActions)[number];
  connectionState?: (typeof enums.connectionState)[number];
  processRole?: (typeof enums.processRole)[number];
  mcpTool?: (typeof enums.mcpTool)[number];
  delivery?: (typeof enums.delivery)[number];
  targetAlias?: string;
  documentAlias?: string;
  count?: number;
  sourceTimestamp?: string;
  sourceSequence?: number;
  sourceInstanceID?: string;
  correlationID?: string;
  code?: (typeof errorCodes)[number];
  failurePhase?: (typeof failurePhases)[number];
  cleanup?: (typeof cleanupStates)[number];
  event: (typeof events)[number];
  execution?: number;
  generation?: number;
  operationId?: string;
  method?: NativeMethod | 'browser';
  tool?: (typeof tools)[number];
  outcome?: 'completed' | 'refused' | 'unknown' | 'failed';
  reason?: (typeof reasons)[number];
  elapsedMs?: number;
  late?: boolean;
  pending?: number;
  requestedDelivery?: (typeof enums.requestedDelivery)[number];
  actualDelivery?: (typeof enums.actualDelivery)[number];
  route?: (typeof enums.route)[number];
  effect?: (typeof enums.effect)[number];
  decision?: (typeof decisions)[number];
  changedFields?: (typeof fields)[number][];
  moved?: boolean;
}
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const hash = (value: unknown) =>
  typeof value === 'string' && /^[0-9a-f]{64}$/i.test(value) ? value.toLowerCase() : 'unavailable';
const positive = (value: unknown, fallback: number) =>
  Number.isSafeInteger(value) && Number(value) > 0 ? Number(value) : fallback;
/** Only own data properties are read: accessors, raw payloads and arbitrary strings cannot enter the journal. */
export function sanitizeDiagnosticEvent(input: unknown): Record<string, unknown> | undefined {
  if (!input || typeof input !== 'object') return;
  const get = (key: string) => Object.getOwnPropertyDescriptor(input, key)?.value;
  const result: Record<string, unknown> = {};
  for (const [key, allowed] of Object.entries(enums)) {
    const value = get(key);
    if (typeof value === 'string' && (allowed as readonly string[]).includes(value))
      result[key] = value;
  }
  if (!result.event) return;
  const origin = normalizeFailureOrigin(get('failureOrigin'));
  if (origin) result.failureOrigin = origin;
  for (const key of ['execution', 'generation', 'pending', 'count', 'sourceSequence']) {
    const value = get(key);
    if (Number.isSafeInteger(value) && value >= 0) result[key] = value;
  }
  const elapsed = get('elapsedMs');
  if (typeof elapsed === 'number' && Number.isFinite(elapsed) && elapsed >= 0)
    result.elapsedMs = elapsed;
  for (const key of ['late', 'moved']) {
    const value = get(key);
    if (typeof value === 'boolean') result[key] = value;
  }
  for (const key of [
    'correlationID',
    'operationId',
    'hostRunID',
    'toolCallID',
    'interactionID',
    'submissionID',
    'spanId',
    'parentSpanId',
    'targetAlias',
    'documentAlias',
    'sourceInstanceID',
    'serviceEpoch',
  ]) {
    const value = get(key);
    if (typeof value === 'string' && uuid.test(value)) result[key] = value.toLowerCase();
  }
  const sourceTimestamp = get('sourceTimestamp');
  if (
    typeof sourceTimestamp === 'string' &&
    /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/.test(sourceTimestamp)
  )
    result.sourceTimestamp = sourceTimestamp;
  const release = get('browserRelease');
  if (typeof release === 'string' && /^[a-f0-9]{64}$/.test(release))
    result.browserRelease = release;
  const changed = get('changedFields');
  if (Array.isArray(changed)) {
    const safe: string[] = [];
    for (let i = 0; i < Math.min(changed.length, fields.length); i++) {
      const value = Object.getOwnPropertyDescriptor(changed, String(i))?.value;
      if (
        typeof value === 'string' &&
        (fields as readonly string[]).includes(value) &&
        !safe.includes(value)
      )
        safe.push(value);
    }
    result.changedFields = safe;
  }
  return result;
}

/** Metadata is correlation only. Call only after authenticated host admission; never inspect model arguments. */
export function hostDiagnosticCorrelation(meta: unknown): DiagnosticCorrelation | undefined {
  try {
    if (!meta || typeof meta !== 'object') return;
    const envelope = Object.getOwnPropertyDescriptor(
      meta,
      'dev.macvoicecompanion/diagnostics',
    )?.value;
    if (
      !envelope ||
      typeof envelope !== 'object' ||
      Object.getOwnPropertyDescriptor(envelope, 'v')?.value !== 1
    )
      return;
    const result: Record<string, string> = {};
    for (const [source, target] of [
      ['runID', 'hostRunID'],
      ['toolCallID', 'toolCallID'],
      ['interactionID', 'interactionID'],
      ['submissionID', 'submissionID'],
    ]) {
      const value = Object.getOwnPropertyDescriptor(envelope, source!)?.value;
      if (value === undefined && source !== 'runID' && source !== 'toolCallID') continue;
      if (typeof value !== 'string' || !uuid.test(value)) return;
      result[target!] = value.toLowerCase();
    }
    return result as unknown as DiagnosticCorrelation;
  } catch {
    return;
  }
}
/** A tracing failure must not change delivery, authorization or cleanup behavior. */
export function emitDiagnostic(
  record: ((event: DiagnosticEvent) => void) | undefined,
  event: DiagnosticEvent,
): void {
  try {
    record?.(event);
  } catch {}
}
export function diagnosticStep<T>(
  record: ((event: DiagnosticEvent) => void) | undefined,
  phase: DiagnosticEvent['phase'],
  work: () => T,
  attributes: Partial<DiagnosticEvent> = {},
): T {
  const spanId = randomUUID(),
    started = performance.now();
  emitDiagnostic(record, { ...attributes, event: 'span_start', phase, spanId });
  try {
    const result = work();
    emitDiagnostic(record, {
      ...attributes,
      event: 'span_end',
      phase,
      spanId,
      outcome: 'completed',
      elapsedMs: performance.now() - started,
    });
    return result;
  } catch (error) {
    emitDiagnostic(record, {
      ...attributes,
      event: 'span_end',
      phase,
      spanId,
      outcome: 'failed',
      elapsedMs: performance.now() - started,
    });
    throw error;
  }
}
export async function diagnosticSpan<T>(
  record: ((event: DiagnosticEvent) => void) | undefined,
  phase: DiagnosticEvent['phase'],
  work: (spanId: string) => Promise<T>,
  attributes: Partial<DiagnosticEvent> = {},
): Promise<T> {
  const spanId = randomUUID(),
    started = performance.now();
  emitDiagnostic(record, { ...attributes, event: 'span_start', phase, spanId });
  try {
    const result = await work(spanId);
    emitDiagnostic(record, {
      ...attributes,
      event: 'span_end',
      phase,
      spanId,
      outcome: 'completed',
      elapsedMs: performance.now() - started,
    });
    return result;
  } catch (error) {
    emitDiagnostic(record, {
      ...attributes,
      event: 'span_end',
      phase,
      spanId,
      outcome: 'failed',
      elapsedMs: performance.now() - started,
    });
    throw error;
  }
}

/** Best effort local diagnostics, never an input authority. Rotation retains at most two bounded files.
 * Retention preserves live/unknown owners and unclassified directories; PID reuse may over-retain.
 * Crash leases can accumulate until another journal opens/closes. No timers or automatic replay. */
export class DiagnosticJournal {
  readonly directory: string;
  private readonly runId = randomUUID();
  private readonly queue: string[] = [];
  private readonly ready: Promise<void>;
  private readonly maxBytes: number;
  private readonly maxQueue: number;
  private readonly keepClosed: number;
  private readonly identity: { runtimeBuild: string; configuredNativeBuild: string };
  private file?: FileHandle;
  private bytes = 0;
  private sequence = 0;
  private disabled = false;
  private closed = false;
  private ownedLease = false;
  private draining?: Promise<void>;
  private closing?: Promise<void>;
  private written = 0;
  private dropped = 0;
  private writeErrors = 0;
  private retentionErrors = 0;
  constructor(
    private readonly baseDirectory: string,
    identity: { runtimeBuild: string; configuredNativeBuild: string },
    options: { maxBytes?: number; maxQueue?: number; keepClosed?: number } = {},
  ) {
    this.directory = join(baseDirectory, this.runId);
    this.identity = {
      runtimeBuild: hash(identity.runtimeBuild),
      configuredNativeBuild: hash(identity.configuredNativeBuild),
    };
    this.maxBytes = positive(options.maxBytes, 256 * 1024);
    this.maxQueue = positive(options.maxQueue, 256);
    this.keepClosed =
      typeof options.keepClosed === 'number' &&
      Number.isSafeInteger(options.keepClosed) &&
      options.keepClosed >= 0
        ? options.keepClosed
        : 4;
    this.ready = this.initialize().catch(() => {
      this.writeErrors++;
      this.disabled = true;
    });
  }
  private async initialize(): Promise<void> {
    await mkdir(this.baseDirectory, { recursive: true, mode: 0o700 });
    const base = await lstat(this.baseDirectory);
    if (!base.isDirectory() || base.isSymbolicLink() || (base.mode & 0o077) !== 0)
      throw new Error('Private directory required');
    await mkdir(this.directory, { mode: 0o700 });
    const lease = await this.create('active.json');
    this.ownedLease = true;
    try {
      await lease.writeFile(JSON.stringify({ pid: process.pid, runId: this.runId }));
    } finally {
      await lease.close();
    }
    this.file = await this.create('events.jsonl');
    await this.prune();
  }
  private create(name: string): Promise<FileHandle> {
    return open(
      join(this.directory, name),
      constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW,
      0o600,
    );
  }
  record(event: DiagnosticEvent): void {
    try {
      if (this.closed || this.disabled || this.queue.length >= this.maxQueue) {
        this.dropped++;
        return;
      }
      const safe = sanitizeDiagnosticEvent(event);
      if (!safe) {
        this.dropped++;
        return;
      }
      const line =
        JSON.stringify({
          ...safe,
          ...this.identity,
          schemaVersion: 2,
          runId: this.runId,
          sequence: ++this.sequence,
          timestamp: new Date().toISOString(),
        }) + '\n';
      if (Buffer.byteLength(line) > this.maxBytes) {
        this.dropped++;
        return;
      }
      this.queue.push(line);
      this.drain();
    } catch {
      this.dropped++;
    }
  }
  private drain(): void {
    if (this.draining) return;
    this.draining = (async () => {
      await this.ready;
      while (this.queue.length) {
        const line = this.queue[0]!;
        if (this.disabled) {
          this.dropped++;
          this.queue.shift();
          continue;
        }
        try {
          const size = Buffer.byteLength(line);
          if (this.bytes + size > this.maxBytes) {
            await this.file!.close();
            this.file = undefined;
            const previous = join(this.directory, 'previous.jsonl');
            try {
              if ((await lstat(previous)).isSymbolicLink()) throw new Error('Symlink refused');
              await unlink(previous);
            } catch (error) {
              if ((error as NodeJS.ErrnoException).code !== 'ENOENT') throw error;
            }
            if ((await lstat(join(this.directory, 'events.jsonl'))).isSymbolicLink())
              throw new Error('Symlink refused');
            await rename(join(this.directory, 'events.jsonl'), previous);
            this.file = await this.create('events.jsonl');
            this.bytes = 0;
          }
          await this.file!.writeFile(line);
          this.bytes += size;
          this.written++;
        } catch {
          this.writeErrors++;
          this.dropped++;
          this.disabled = true;
        } finally {
          this.queue.shift();
        }
      }
    })().finally(() => {
      this.draining = undefined;
      if (this.queue.length) this.drain();
    });
  }
  async flush(): Promise<void> {
    await this.ready;
    while (this.draining) await this.draining;
  }
  /** Opt-in, bounded read-only-evaluation barrier while the host remains alive.
   * The separate inspector must authenticate every file prefix before treating
   * this as a complete capture. This never grants input authority. */
  async checkpoint(): Promise<boolean> {
    let temporary: string | undefined;
    try {
      await this.flush();
      if (this.closed || this.disabled || this.queue.length || !this.ownedLease) return false;
      await this.file?.sync();
      const health = this.health();
      const files: { name: string; bytes: number; sha256: string }[] = [];
      let remaining = health.written;
      for (const name of ['previous.jsonl', 'events.jsonl']) {
        const path = join(this.directory, name);
        let data: Buffer;
        try {
          const source = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW);
          try {
            const info = await source.stat();
            if (!info.isFile() || info.size > this.maxBytes) return false;
            data = await source.readFile();
            if (data.byteLength > this.maxBytes) return false;
          } finally {
            await source.close();
          }
        } catch (error) {
          if ((error as NodeJS.ErrnoException).code === 'ENOENT') continue;
          return false;
        }
        // A concurrent append may extend beyond this barrier. Pin exactly
        // the first `written` newline-delimited records, not later operations.
        let bytes = 0;
        while (remaining > 0) {
          const newline = data.indexOf(10, bytes);
          if (newline < 0) break;
          bytes = newline + 1;
          remaining--;
        }
        files.push({
          name,
          bytes,
          sha256: createHash('sha256').update(data.subarray(0, bytes)).digest('hex'),
        });
      }
      if (remaining !== 0) return false;
      temporary = `checkpoint-${randomUUID()}.tmp`;
      const marker = await this.create(temporary);
      try {
        await marker.writeFile(JSON.stringify({ runId: this.runId, captureHealth: health, files }));
        await marker.sync();
      } finally {
        await marker.close();
      }
      await rename(join(this.directory, temporary), join(this.directory, 'checkpoint.json'));
      temporary = undefined;
      return true;
    } catch {
      this.retentionErrors++;
      return false;
    } finally {
      if (temporary) await unlink(join(this.directory, temporary)).catch(() => {});
    }
  }
  close(): Promise<void> {
    return (this.closing ??= (async () => {
      this.closed = true;
      await this.flush();
      let closed = true;
      try {
        await this.file?.close();
        this.file = undefined;
      } catch {
        this.writeErrors++;
        closed = false;
      }
      if (this.ownedLease && closed) {
        try {
          const marker = await this.create('closed.json');
          try {
            await marker.writeFile(
              JSON.stringify({ runId: this.runId, captureHealth: this.health() }),
            );
          } finally {
            await marker.close();
          }
          await unlink(join(this.directory, 'active.json'));
          this.ownedLease = false;
        } catch {
          this.retentionErrors++;
        }
      }
      await this.prune();
    })());
  }
  health() {
    return {
      runId: this.runId,
      queued: this.queue.length,
      written: this.written,
      dropped: this.dropped,
      writeErrors: this.writeErrors,
      retentionErrors: this.retentionErrors,
    };
  }
  private async prune(): Promise<void> {
    try {
      const candidates: { path: string; time: number }[] = [];
      for (const name of await readdir(this.baseDirectory)) {
        if (!uuid.test(name)) continue;
        const path = join(this.baseDirectory, name);
        try {
          const stat = await lstat(path);
          if (!stat.isDirectory() || stat.isSymbolicLink()) continue;
          let removable = false;
          try {
            const lease = await open(
              join(path, 'active.json'),
              constants.O_RDONLY | constants.O_NOFOLLOW,
            );
            let value;
            try {
              if ((await lease.stat()).size > 1024) continue;
              value = JSON.parse(await lease.readFile('utf8'));
            } finally {
              await lease.close();
            }
            if (value.runId !== name || !Number.isSafeInteger(value.pid) || value.pid <= 0)
              continue;
            try {
              process.kill(value.pid, 0);
            } catch (error) {
              if ((error as NodeJS.ErrnoException).code === 'ESRCH') removable = true;
            }
          } catch (error) {
            if ((error as NodeJS.ErrnoException).code !== 'ENOENT') {
              if (!(error instanceof SyntaxError)) this.retentionErrors++;
              continue;
            }
            const marker = await open(
              join(path, 'closed.json'),
              constants.O_RDONLY | constants.O_NOFOLLOW,
            );
            try {
              if ((await marker.stat()).size <= 1024)
                removable = JSON.parse(await marker.readFile('utf8')).runId === name;
            } finally {
              await marker.close();
            }
          }
          if (removable) candidates.push({ path, time: stat.mtimeMs });
        } catch (error) {
          /* Unknown owners stay; concurrent removal is harmless. */
          if (!(error instanceof SyntaxError) && (error as NodeJS.ErrnoException).code !== 'ENOENT')
            this.retentionErrors++;
        }
      }
      candidates.sort((a, b) => b.time - a.time || b.path.localeCompare(a.path));
      for (const candidate of candidates.slice(this.keepClosed))
        try {
          await rm(candidate.path, { recursive: true, force: true });
        } catch {
          this.retentionErrors++;
        }
    } catch {
      this.retentionErrors++;
    }
  }
}
