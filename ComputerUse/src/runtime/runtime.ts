import { nativeDocumentation } from '../native/documentation.js';
import { ControlFailure, controlFailure, type ControlIssue } from '../shared/control-error.js';
import { normalizeFailureOrigin, type FailureOrigin } from '../shared/failure-origin.js';
import { fork, type ChildProcess } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { imageOutput } from './image-output.js';
import {
  MAX_CODE_BYTES,
  MAX_EXECUTION_MS,
  MAX_IMAGE_OUTPUT_BYTES,
  MAX_IPC_BYTES,
  MAX_RESULT_BYTES,
  MAX_TEXT_ITEM_BYTES,
  MAX_TEXT_OUTPUT_BYTES,
  MAX_WORKER_OLD_SPACE_MB,
  boundedWireBytes,
} from '../shared/resource-limits.js';
import {
  DiagnosticJournal,
  diagnosticSpan,
  type DiagnosticEvent,
  type DiagnosticTrace,
} from '../diagnostics/journal.js';
import {
  validateNative,
  NoDispatchError,
  NativeOperationError,
  observationMethods,
  type Content,
  type NativeProvider,
  type NativeCallRecord,
} from '../native/contract.js';

export interface ExecutionResult {
  [key: string]: unknown;
  content: Content[];
  isError?: boolean;
  structuredContent: {
    error?: ControlIssue;
    failureOrigin?: FailureOrigin;
    failures?: ControlIssue[];
    outcome: 'completed' | 'failed' | 'unknown';
    generation: number;
    nativePending: number;
    nativeCalls: NativeCallRecord[];
    nativeCallsOmitted: number;
    diagnostics?: ReturnType<DiagnosticJournal['health']>;
  };
}
type Execution = {
  trace: DiagnosticTrace;
  failure?: ControlIssue;
  failures: ControlIssue[];
  id: number;
  generation: number;
  startedAt: number;
  authorize?: () => void;
  revocationReason?: DiagnosticEvent['reason'];
  content: Content[];
  receiptBytes: number;
  hasCompletedInput: boolean;
  textBytes: number;
  imageBytes: number;
  resolve: (result: ExecutionResult) => void;
  timer: NodeJS.Timeout;
  signal: AbortController;
  revoked: boolean;
  dispatched: Set<string>;
  unknown: boolean;
  nativeCalls: NativeCallRecord[];
  nativeCallsOmitted: number;
};

/** One supervised evaluator and one native-operation lane per MCP connection. */
export class Runtime {
  private worker?: ChildProcess;
  private starting?: Promise<void>;
  private active?: Execution;
  private sequence = 0;
  private generation = 0;
  private closed = false;
  private inFlight = new Set<string>();

  private drainWaiters = new Set<() => void>();
  private nativeRetirement?: Promise<void>;
  private nativeCleanup: 'idle' | 'pending' | 'failed' = 'idle';

  private lastTrace?: DiagnosticTrace;
  constructor(
    private readonly provider: NativeProvider,
    private readonly diagnostics?: DiagnosticJournal,
  ) {}
  private async ensureWorker(): Promise<void> {
    if (this.closed) throw new Error('Runtime closed');
    if (this.starting) return this.starting;
    if (this.worker?.connected) return;
    const worker = fork(fileURLToPath(new URL('./worker.js', import.meta.url)), [], {
      execArgv: [
        '--experimental-vm-modules',
        '--disable-warning=ExperimentalWarning',
        `--max-old-space-size=${MAX_WORKER_OLD_SPACE_MB}`,
      ],
      env: { PATH: process.env.PATH, HOME: process.env.HOME, TMPDIR: process.env.TMPDIR },
      stdio: ['ignore', 'ignore', 'pipe', 'ipc'],
    });
    this.worker = worker;
    this.starting = new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => {
        worker.kill('SIGKILL');
        reject(new Error('Evaluator startup timed out'));
      }, 10000);
      const ready = (message: any) => {
        if (message.kind === 'ready') {
          clearTimeout(timer);
          worker.off('message', ready);
          resolve();
        }
      };
      worker.on('message', ready);
      worker.once('error', (error) => {
        clearTimeout(timer);
        reject(error);
      });
      worker.once('exit', () => {
        clearTimeout(timer);
        reject(new Error('Evaluator exited before startup'));
      });
    }).finally(() => {
      this.starting = undefined;
    });
    worker.on('message', (message) => void this.onMessage(worker, message));
    worker.on('exit', () => {
      if (this.worker !== worker) return;
      this.worker = undefined;
      if (this.active) {
        this.revoke('Evaluator exited; dispatched native effects may be unknown', 'worker_exit');
        this.finish('Evaluator exited', true);
      }
    });
    worker.stderr?.on('data', () => {
      /* Worker diagnostics cannot corrupt MCP stdout or expose evaluated content. */
    });
    return this.starting;
  }
  async execute(
    code: string,
    timeoutMs = 30000,
    signal?: AbortSignal,
    authorize?: () => void,
    diagnosticContext: DiagnosticTrace = {},
  ): Promise<ExecutionResult> {
    authorize?.();
    if (!Number.isSafeInteger(timeoutMs) || timeoutMs < 1 || timeoutMs > MAX_EXECUTION_MS)
      throw new RangeError('Execution timeout exceeds limit');
    if (typeof code !== 'string' || Buffer.byteLength(code, 'utf8') > MAX_CODE_BYTES)
      throw new RangeError('Execution code exceeds byte limit');
    if (this.closed) throw new Error('Runtime closed');
    if (this.active) throw new Error('Evaluator busy; wait for the active cell or reset it');
    // Reserve before awaiting startup so two simultaneous requests cannot both enter.
    const id = ++this.sequence,
      generation = this.generation;
    const trace: DiagnosticTrace = {
      ...diagnosticContext,
      parentSpanId: diagnosticContext.spanId,
      spanId: randomUUID(),
    };
    this.lastTrace = trace;
    const result = new Promise<ExecutionResult>((resolve) => {
      const timer = setTimeout(
        () => {
          if (this.active?.id !== id) return;
          this.revoke(
            'Execution timed out; kernel reset. Native effects already dispatched may be unknown',
            'timeout',
          );
          this.killWorker();
          this.finish('Execution timed out; kernel reset', true);
        },
        Math.min(timeoutMs, 2147483647),
      );
      this.active = {
        trace,
        id,
        generation: this.generation,
        startedAt: performance.now(),
        authorize,
        content: [],
        receiptBytes: 0,
        hasCompletedInput: false,
        textBytes: 0,
        imageBytes: 0,
        failures: [],
        resolve,
        timer,
        signal: new AbortController(),
        revoked: false,
        dispatched: new Set(),
        unknown: false,
        nativeCalls: [],
        nativeCallsOmitted: 0,
      };
      this.diagnostics?.record({
        ...trace,
        event: 'execution_start',
        execution: id,
        generation: this.generation,
      });
    });
    const abort = () => {
      if (this.active?.id !== id) return;
      this.revoke('Execution cancelled; dispatched native effects may be unknown', 'cancelled');
      this.killWorker();
      this.finish('Execution cancelled; kernel reset', true);
    };
    signal?.addEventListener('abort', abort, { once: true });
    try {
      if (signal?.aborted) abort();
      if (this.activeId() === id) {
        const connectionState = this.worker?.connected ? 'reused' : 'cold';
        await diagnosticSpan(
          (event) =>
            this.diagnostics?.record({
              ...trace,
              ...event,
              parentSpanId: trace.spanId,
              execution: id,
              generation,
              late: this.active?.id !== id || this.active.revoked,
            }),
          'evaluator_startup',
          () => this.ensureWorker(),
          { connectionState, processRole: 'server' },
        );
        authorize?.();
        if (this.activeId() === id)
          this.worker!.send({
            kind: 'evaluate',
            execution: id,
            code,
            timeoutMs: Math.min(timeoutMs, 2147483647),
          });
      }
    } catch (error) {
      if (this.activeId() === id) this.finish(String(error), true);
    }
    return result.finally(() => signal?.removeEventListener('abort', abort));
  }
  private activeId() {
    return this.active?.id;
  }
  private async onMessage(worker: ChildProcess, message: any): Promise<void> {
    if (worker !== this.worker) return;
    if (message.kind === 'memory_limit' && !this.active) {
      this.killWorker();
      return;
    }
    const active = this.active;
    if (!active || message.execution !== active.id) return;
    try {
      active.authorize?.();
    } catch (error) {
      // Silently dropping a late worker message leaves the cell unresolved
      // until its deadline, which misclassifies authorization loss as a JS
      // timeout. Revoke the exact generation now; never forward host errors
      // verbatim because they may contain confidential authorization detail.
      const failure =
        error instanceof ControlFailure
          ? error
          : controlFailure(
              'authorization_revoked',
              'authorization',
              'Evaluator authorization is no longer valid',
              'reconnect',
              'not_dispatched',
            );
      active.failure = failure.issue;
      if (active.failures.length < 16) active.failures.push(failure.issue);
      this.revoke('Evaluator authorization lost; kernel reset', 'reset');
      this.killWorker();
      this.finish('Evaluator authorization lost; kernel reset', true);
      return;
    }
    if (message.kind === 'execution_timeout') {
      this.revoke(
        'Execution timed out; kernel reset. Native effects already dispatched may be unknown',
        'worker_timeout',
      );
      this.killWorker();
      this.finish('Execution timed out; kernel reset', true);
      return;
    }
    if (message.kind === 'timer_exception' || message.kind === 'unhandled_rejection') {
      // An uncaught callback or a genuinely unhandled rejection during a
      // suspended root cell cannot be safely resumed. The worker has already
      // fenced this execution; retire it and preserve native uncertainty.
      const timerException = message.kind === 'timer_exception';
      const failureMessage = timerException
        ? 'Uncaught timer callback; kernel reset'
        : 'Unhandled promise rejection during pending execution; kernel reset';
      this.revoke(failureMessage, 'evaluation_error');
      this.killWorker();
      this.finish(failureMessage, true, {
        kind: timerException ? 'js_exception' : 'js_rejection',
        stage: timerException ? 'execute' : 'settle',
      });
      return;
    }
    if (message.kind === 'output') {
      if (active.revoked) return;
      try {
        const item = message.content;
        if (item?.type === 'text' && typeof item.text === 'string') {
          const size = Buffer.byteLength(item.text, 'utf8');
          if (size > MAX_TEXT_ITEM_BYTES || active.textBytes + size > MAX_TEXT_OUTPUT_BYTES)
            throw new Error('Text output exceeds limit');
          active.textBytes += size;
          active.content.push({ type: 'text', text: item.text });
        } else if (item?.type === 'image') {
          const image = imageOutput(`data:${item.mimeType};base64,${item.data}`);
          const size = Buffer.byteLength(image.data, 'base64');
          if (active.imageBytes + size > MAX_IMAGE_OUTPUT_BYTES)
            throw new Error('Image output exceeds aggregate limit');
          active.imageBytes += size;
          active.content.push(image);
        } else throw new Error('Invalid evaluator output');
      } catch (error) {
        this.revoke('Invalid evaluator output', 'invalid_output');
        this.killWorker();
        this.finish(String(error), true);
      }
      return;
    }
    if (message.kind === 'resource_limit' || message.kind === 'memory_limit') {
      const reason =
        message.kind === 'memory_limit'
          ? 'Worker memory limit exceeded'
          : 'Evaluator IPC or output limit exceeded';
      this.revoke(reason, 'invalid_output');
      this.killWorker();
      this.finish(`${reason}; kernel reset`, true);
      return;
    }
    if (message.kind === 'pending_async_work') {
      this.revoke('Unresolved async work; kernel reset', 'pending_work');
      this.killWorker();
      this.finish('Unresolved async work; kernel reset', true);
      return;
    }
    if (message.kind === 'done') {
      // A worker completion must never orphan a native response. Fail closed if
      // evaluator task accounting regresses; retain pending effects as unknown.
      if (active.dispatched.size) {
        this.revoke(
          'Evaluator completed while native work remained pending; effects may be unknown',
          'pending_work',
        );
        this.killWorker();
        this.finish('Evaluator completed while native work remained pending; kernel reset', true);
        return;
      }
      this.finish(message.error, Boolean(message.error), message.failureOrigin);
      return;
    }
    if (message.kind !== 'rpc') return;
    const respond = (
      value: unknown,
      error?: string,
      origin?: FailureOrigin,
      nativeResult?: Record<string, unknown>,
    ) => {
      try {
        if (
          boundedWireBytes({
            kind: 'rpc_result',
            id: message.id,
            ...(error ? { error, nativeResult } : { value }),
          }) > MAX_IPC_BYTES
        )
          throw new Error('Native response exceeds IPC limit');
      } catch {
        if (this.active?.id === active.id) {
          this.revoke('Native response exceeds IPC limit', 'invalid_output');
          this.killWorker();
          this.finish('Native response exceeds IPC limit; kernel reset', true);
        }
        return;
      }
      if (this.worker === worker && this.active?.id === active.id && worker.connected)
        worker.send({
          kind: 'rpc_result',
          id: message.id,
          ...(error
            ? { error, nativeResult, ...(origin ? { failureOrigin: origin } : {}) }
            : { value }),
        });
    };
    let validated: ReturnType<typeof validateNative>;
    try {
      if (active.revoked || active.generation !== this.generation)
        throw new Error('Execution revoked; no native input sent');
      if (this.nativeCleanup !== 'idle')
        throw new NoDispatchError(
          `Native session cleanup ${this.nativeCleanup}; reset retries exact cleanup, no input sent`,
        );
      if (this.inFlight.size)
        throw new Error(
          'Native executor busy or prior dispatched operation unresolved; no input sent',
        );
      validated = validateNative(message.method, message.args);
    } catch (error) {
      this.diagnostics?.record({
        ...active.trace,
        event: 'native_end',
        execution: active.id,
        generation: active.generation,
        outcome: 'refused',
        reason: 'no_dispatch',
      });
      respond(undefined, error instanceof Error ? error.message : String(error), {
        kind: 'native_refusal',
        stage: 'native',
      });
      return;
    }
    const operationId = randomUUID();
    const startedAt = performance.now();
    // A provider promise resolving is not a native delivery receipt. Retain
    // effects recorded by this operation even if a later lookup refuses.
    let completedReceipt = false;
    let unknownReceipt = false;
    const { hostRunID, toolCallID, interactionID, submissionID } = active.trace;
    const correlation = { hostRunID, toolCallID, interactionID, submissionID };

    const trace = (event: DiagnosticEvent) =>
      this.diagnostics?.record({
        spanId: operationId,
        parentSpanId: active.trace.spanId,
        ...event,
        ...correlation,
        execution: active.id,
        generation: active.generation,
        operationId,
        late: this.active !== active || active.revoked,
      });
    trace({ event: 'native_start', method: validated.method });
    this.inFlight.add(operationId);
    active.dispatched.add(operationId);
    try {
      const dispatchContext = {
        operationId,
        generation: active.generation,
        signal: active.signal.signal,
        authorize: active.authorize,
        recordNativeCall: (record: NativeCallRecord) => {
          if (record.outcome === 'completed') completedReceipt = true;
          if (record.outcome === 'unknown') unknownReceipt = true;
          // The journal validates this adapter receipt against closed enums;
          // arbitrary provider strings never become diagnostic payloads.
          const { result: _nativeResult, message: _nativeMessage, ...metadata } = record;
          trace({ event: 'native_receipt', ...metadata } as DiagnosticEvent);
          if (this.active !== active) return;
          if (record.outcome === 'completed') active.hasCompletedInput = true;
          const entry = { ...record, operationId };
          if (active.nativeCalls.length < 256 && active.receiptBytes <= MAX_RESULT_BYTES) {
            active.receiptBytes += boundedWireBytes(entry);
            if (active.receiptBytes <= MAX_RESULT_BYTES) {
              active.nativeCalls.push(entry);
              return;
            }
          }
          ++active.nativeCallsOmitted;
        },
        recordDiagnostic: trace,
      };
      const value = await this.provider.call(validated.method, validated.args, dispatchContext);
      if (!observationMethods.includes(validated.method) && (!completedReceipt || unknownReceipt))
        throw controlFailure(
          'execution_failed',
          'dispatch',
          'Native input finished without an unambiguous completed receipt; effects may be unknown',
          'fresh_observation',
          'unknown',
        );
      const screenshotBytes = (value as { screenshotBytes?: unknown } | undefined)?.screenshotBytes;
      trace({
        event: 'native_end',
        method: validated.method,
        outcome: active.revoked ? 'unknown' : 'completed',
        ...(validated.method === 'get_app_state'
          ? {
              imageReturned: Array.isArray(screenshotBytes) && screenshotBytes.length > 0,
            }
          : {}),
        ...(active.revocationReason ? { reason: active.revocationReason } : {}),
        elapsedMs: performance.now() - startedAt,
      });
      if (active.revoked || active.generation !== this.generation) {
        active.unknown = true;
        respond(undefined, 'Operation outcome unknown after revocation; no retry was attempted');
      } else respond(value);
    } catch (error) {
      const reportedNoDispatch =
        error instanceof NoDispatchError ||
        (error instanceof NativeOperationError && error.noInput) ||
        (error instanceof ControlFailure && error.issue.delivery === 'not_dispatched');
      const refusal = reportedNoDispatch && !completedReceipt && !unknownReceipt;
      const delivery =
        unknownReceipt || (error instanceof ControlFailure && error.issue.delivery === 'unknown')
          ? 'unknown'
          : reportedNoDispatch
            ? completedReceipt
              ? 'dispatched'
              : 'not_dispatched'
            : (error instanceof NativeOperationError && error.deliveredPartial) ||
                (error instanceof ControlFailure && error.issue.delivery === 'dispatched')
              ? 'dispatched'
              : 'unknown';
      const failure =
        error instanceof ControlFailure
          ? new ControlFailure(error.message, { ...error.issue, delivery })
          : controlFailure(
              'execution_failed',
              'dispatch',
              error instanceof Error ? error.message : String(error),
              'fresh_observation',
              delivery,
            );
      active.failure = failure.issue;
      if (active.failures.length < 16) active.failures.push(failure.issue);
      trace({
        event: 'native_end',
        method: validated.method,
        outcome: refusal ? 'refused' : delivery === 'dispatched' ? 'failed' : 'unknown',
        reason: refusal ? 'no_dispatch' : (active.revocationReason ?? 'provider_error'),
        failurePhase: failure.issue.phase,
        cleanup: failure.issue.cleanup,
        code: failure.issue.code,
        correlationID: failure.issue.correlationID,
        elapsedMs: performance.now() - startedAt,
      });
      if (delivery === 'unknown') active.unknown = true;
      respond(
        undefined,
        `${failure.issue.code}: ${failure.message}. Recovery: ${failure.issue.recovery}; delivery: ${failure.issue.delivery}; reference: ${failure.issue.correlationID}`,
        refusal
          ? { kind: 'native_refusal', stage: 'native' }
          : { kind: 'native_uncertain', stage: 'native' },
        error instanceof NativeOperationError ? error.nativeResult : undefined,
      );
    } finally {
      this.inFlight.delete(operationId);
      active.dispatched.delete(operationId);
      if (!this.inFlight.size) {
        for (const resolve of this.drainWaiters) resolve();
        this.drainWaiters.clear();
      }
    }
  }
  private revoke(reason: string, code: DiagnosticEvent['reason'] = 'reset'): void {
    const active = this.active,
      trace = active?.trace ?? this.lastTrace;
    ++this.generation;
    this.diagnostics?.record({
      ...trace,
      event: 'revoke',
      execution: active?.id,
      generation: this.generation,
      reason: code,
      pending: this.inFlight.size,
    });
    // Native retirement owns its own lifetime; killing the evaluator must not
    // kill the exact session cleanup needed before another generation acts.
    if (this.provider.revoke) {
      this.nativeCleanup = 'pending';
      const retirement = (async () => {
        const results = await Promise.allSettled([
          Promise.resolve().then(() => this.provider.revoke?.()),
        ]);
        if (results.some((result) => result.status === 'rejected'))
          throw new Error('Provider cleanup unconfirmed');
      })();
      this.nativeRetirement = retirement;
      void retirement.then(
        () => {
          if (this.nativeRetirement === retirement) this.nativeCleanup = 'idle';
          this.diagnostics?.record({
            ...trace,
            event: 'cleanup',
            outcome: 'completed',
            reason: 'cleanup_confirmed',
          });
        },
        () => {
          if (this.nativeRetirement === retirement) this.nativeCleanup = 'failed';
          this.diagnostics?.record({
            ...trace,
            event: 'cleanup',
            outcome: 'unknown',
            reason: 'cleanup_failed',
          });
        },
      );
    }
    if (!active) return;
    active.revoked = true;
    active.revocationReason = code;
    active.signal.abort();
    if (active.dispatched.size) active.unknown = true;
    active.content.push({ type: 'text', text: reason });
  }
  private finish(error?: string, isError = false, originFromWorker?: unknown): void {
    const active = this.active;
    if (!active) return;
    clearTimeout(active.timer);
    this.active = undefined;
    if (error) active.content.push({ type: 'text', text: error });
    // A JS catch only handles the rejected promise, not the possibility that
    // native input already took effect. Swift relies on isError to fail the tool.
    const caughtUncertainNative = active.unknown && !isError;
    if (caughtUncertainNative)
      active.content.push({
        type: 'text',
        text: 'Native operation outcome unknown; observe desktop state before retrying.',
      });
    const failed = isError || caughtUncertainNative;
    const outcome = active.unknown ? 'unknown' : failed ? 'failed' : 'completed';
    const failureOrigin: FailureOrigin | undefined = !failed
      ? undefined
      : caughtUncertainNative
        ? { kind: 'native_uncertain', stage: 'native' }
        : active.revocationReason === 'worker_timeout' || active.revocationReason === 'timeout'
          ? { kind: 'deadline', stage: 'worker' }
          : active.revocationReason === 'worker_exit' || active.revocationReason === 'pending_work'
            ? { kind: 'worker_failure', stage: 'worker' }
            : active.revocationReason && active.revocationReason !== 'evaluation_error'
              ? { kind: 'unclassified', stage: 'unknown' }
              : (normalizeFailureOrigin(originFromWorker) ?? {
                  kind: 'unclassified',
                  stage: 'unknown',
                });
    const delivered = active.hasCompletedInput;
    const delivery = active.unknown
      ? 'unknown'
      : delivered || active.failure?.delivery === 'dispatched'
        ? 'dispatched'
        : 'not_dispatched';
    const failure = failed
      ? ({
          ...(active.failure ??
            controlFailure(
              'execution_failed',
              'evaluation',
              'Execution failed',
              'fresh_observation',
            ).issue),
          delivery,
          cleanup:
            this.nativeCleanup === 'failed'
              ? 'unconfirmed'
              : this.nativeCleanup === 'pending'
                ? 'pending'
                : 'not_required',
        } as ControlIssue)
      : undefined;
    const response: ExecutionResult = {
      content: active.content,
      isError: failed || undefined,
      structuredContent: {
        ...(failure ? { error: failure } : {}),
        ...(failureOrigin ? { failureOrigin } : {}),
        ...(active.failures.length ? { failures: active.failures } : {}),
        outcome,
        generation: active.generation,
        nativePending: this.inFlight.size,
        nativeCalls: [...active.nativeCalls],
        nativeCallsOmitted: active.nativeCallsOmitted,
        ...(this.diagnostics ? { diagnostics: this.diagnostics.health() } : {}),
      },
    };
    let oversize = false;
    try {
      oversize =
        active.receiptBytes > MAX_RESULT_BYTES || boundedWireBytes(response) > MAX_RESULT_BYTES;
    } catch {
      oversize = true;
    }
    if (oversize) {
      // The final MCP result also crosses Swift IPC. Do not permit individually
      // valid output items and errors to combine into an oversized frame.
      this.killWorker();
      response.content = [
        { type: 'text', text: 'Evaluator result exceeds output limit; kernel reset' },
      ];
      response.isError = true;
      response.structuredContent.outcome = active.unknown ? 'unknown' : 'failed';
      response.structuredContent.error = {
        ...controlFailure(
          'execution_failed',
          'evaluation',
          'Evaluator output limit exceeded',
          'fresh_observation',
        ).issue,
        delivery,
        cleanup: failure?.cleanup ?? 'not_required',
      };
      response.structuredContent.failureOrigin = { kind: 'worker_failure', stage: 'worker' };
      response.structuredContent.nativeCalls = [];
      response.structuredContent.nativeCallsOmitted += active.nativeCalls.length;
      delete response.structuredContent.failures;
    }
    this.diagnostics?.record({
      ...active.trace,
      event: 'execution_end',
      execution: active.id,
      generation: active.generation,
      outcome: response.structuredContent.outcome,
      elapsedMs: performance.now() - active.startedAt,
      pending: this.inFlight.size,
      ...(response.structuredContent.failureOrigin
        ? { failureOrigin: response.structuredContent.failureOrigin }
        : {}),
      ...(oversize
        ? { reason: 'invalid_output' as const }
        : active.revocationReason
          ? { reason: active.revocationReason }
          : caughtUncertainNative
            ? { reason: 'provider_error' as const }
            : failed
              ? { reason: 'evaluation_error' as const }
              : {}),
    });
    active.resolve(response);
  }
  private killWorker() {
    const worker = this.worker;
    this.worker = undefined;
    this.starting = undefined;
    worker?.kill('SIGKILL');
  }
  async reset(
    reason: DiagnosticEvent['reason'] = 'reset',
  ): Promise<{ nativePending: number; nativeCleanup: 'idle' | 'pending' | 'failed' }> {
    this.revoke('Kernel reset; dispatched native effects may be unknown', reason);
    this.killWorker();
    this.finish('Kernel reset', true);
    return { nativePending: this.inFlight.size, nativeCleanup: this.nativeCleanup };
  }
  /** Host acknowledgement waits for provider retirement AND dispatched replies.
   * This does not prove absence of application effects after delivered input. */
  async retire(reason: DiagnosticEvent['reason'] = 'reset'): Promise<void> {
    await this.reset(reason);
    let waiter: (() => void) | undefined;
    const drained = this.inFlight.size
      ? new Promise<void>((resolve) => {
          waiter = resolve;
          this.drainWaiters.add(resolve);
        })
      : Promise.resolve();
    try {
      await Promise.all([this.nativeRetirement, drained]);
    } finally {
      if (waiter) this.drainWaiters.delete(waiter);
    }
  }
  async settle(): Promise<void> {
    let waiter: (() => void) | undefined;
    const drained = this.inFlight.size
      ? new Promise<void>((resolve) => {
          waiter = resolve;
          this.drainWaiters.add(resolve);
        })
      : Promise.resolve();
    try {
      await Promise.all([this.nativeRetirement, drained]);
      if (this.nativeCleanup === 'failed')
        throw controlFailure(
          'cleanup_unconfirmed',
          'cleanup',
          'Exact native cleanup is unconfirmed. Retry cleanup through Reconnect; do not replay input.',
          'reconnect',
          'unknown',
          'unconfirmed',
        );
    } finally {
      if (waiter) this.drainWaiters.delete(waiter);
    }
  }
  async close(): Promise<void> {
    try {
      if (!this.closed) {
        this.closed = true;
        this.diagnostics?.record({
          ...this.lastTrace,
          event: 'cleanup',
          reason: 'close',
          pending: this.inFlight.size,
        });
        await this.reset();
      }
      const cleanup = await Promise.allSettled([
        Promise.resolve().then(() => this.provider.close?.()),
      ]);
      if (cleanup.some((result) => result.status === 'rejected'))
        throw new Error('Provider close unconfirmed');
      // Retirement callbacks retain their own lifetime, including late native
      // receipts. A final provider close supersedes an earlier failed attempt.
      await this.nativeRetirement?.catch(() => undefined);
      this.diagnostics?.record({
        ...this.lastTrace,
        event: 'cleanup',
        outcome: 'completed',
        reason: 'cleanup_confirmed',
      });
      await this.diagnostics?.close();
    } catch (error) {
      this.diagnostics?.record({
        ...this.lastTrace,
        event: 'cleanup',
        outcome: 'unknown',
        reason: 'cleanup_failed',
      });
      await this.diagnostics?.flush();
      throw error;
    }
  }
  documentation() {
    return nativeDocumentation;
  }
}
