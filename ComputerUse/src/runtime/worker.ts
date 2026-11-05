import vm from 'node:vm';
import { types } from 'node:util';
import { AsyncLocalStorage, createHook } from 'node:async_hooks';
import { performance as hostPerformance } from 'node:perf_hooks';
import { readFile, realpath } from 'node:fs/promises';
import { createRequire, isBuiltin } from 'node:module';
import { dirname, isAbsolute, join, relative } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { parse } from 'acorn';
import { wrapAsync } from './repl.js';
import { facadeFactory } from './facade.js';
import { imageOutput } from './image-output.js';
import { normalizeFailureOrigin, type FailureOrigin } from '../shared/failure-origin.js';
import {
  MAX_CODE_BYTES,
  MAX_EXECUTION_MS,
  MAX_IMAGE_BYTES,
  MAX_IPC_BYTES,
  MAX_RPC_REQUEST_BYTES,
  MAX_TEXT_ITEM_BYTES,
  MAX_WORKER_RSS_BYTES,
} from '../shared/resource-limits.js';

// An independent worker is the kill boundary. VM is capability reduction, not an OS sandbox.
const context = vm.createContext({}, { codeGeneration: { strings: false, wasm: false } });
const executions = new AsyncLocalStorage<number>();
let current: number | undefined;
// Track unresolved evaluator promises, including native async/await jobs. A
// callback from a completed cell must not run in a later cell's shared realm.
const realmPromise = vm.runInContext('Promise', context) as PromiseConstructor;
const pendingRealmPromises = new Map<number, number>();
createHook({
  init(asyncId, type, _triggerAsyncId, resource) {
    const execution = executions.getStore();
    if (
      type === 'PROMISE' &&
      execution !== undefined &&
      execution === current &&
      resource instanceof realmPromise
    )
      pendingRealmPromises.set(asyncId, execution);
  },
  promiseResolve(asyncId) {
    pendingRealmPromises.delete(asyncId);
  },
}).enable();
function hasPendingRealmPromises(execution: number): boolean {
  for (const owner of pendingRealmPromises.values()) if (owner === execution) return true;
  return false;
}
const unhandledFailures = new Map<number, { message: string; origin?: FailureOrigin }>();
const failureOrigins = new Map<number, FailureOrigin>();
const completionReady = new Set<number>();
function syntaxAccepted(code: string): boolean {
  try {
    parse(code, {
      ecmaVersion: 'latest',
      allowAwaitOutsideFunction: true,
      allowReturnOutsideFunction: true,
    });
    return true;
  } catch {
    return false;
  }
}
const errorMessage = (error: unknown): string => {
  try {
    return String((error as any)?.message ?? error);
  } catch {
    return 'Unhandled rejection';
  }
};
// Evaluator promises remain in their own realm. This process hook observes actual
// unhandled rejections without attaching handlers that would change JS semantics.
process.on('unhandledRejection', (error) => {
  const execution = executions.getStore();
  if (execution !== undefined && execution === current && !unhandledFailures.has(execution)) {
    unhandledFailures.set(execution, {
      message: errorMessage(error),
      origin: normalizeFailureOrigin(controls.originOf(error)),
    });
    if (!completionReady.has(execution)) {
      // The root cell is still awaiting a promise. Merely recording an
      // unrelated unhandled rejection would leave it stuck until timeout and
      // incorrectly label the cause as a deadline. A suspended root cannot be
      // safely left running after we report failure: fence this kernel now.
      current = undefined;
      cancelExecutionTimers(execution);
      controls.end();
      send({ kind: 'unhandled_rejection', execution });
    }
  }
});
let moduleDirectories: string[] = [];
const modules = new Map<string, vm.Module>();
const send = (message: unknown) => process.send?.(message);
// RSS is a secondary watchdog; --max-old-space-size is the primary heap ceiling.
const memoryWatchdog = setInterval(() => {
  if (process.memoryUsage().rss > MAX_WORKER_RSS_BYTES) {
    send({ kind: 'memory_limit', execution: current });
    clearInterval(memoryWatchdog);
  }
}, 250);
memoryWatchdog.unref();
const bridge = (raw: unknown): string | undefined => {
  try {
    const execution = executions.getStore();
    if (execution === undefined || execution !== current)
      throw new Error('Execution expired; no native dispatch or output allowed');
    if (typeof raw !== 'string') throw new Error('Bridge requires JSON');
    if (Buffer.byteLength(raw, 'utf8') > MAX_IPC_BYTES) {
      send({ kind: 'resource_limit', execution });
      throw new Error('Evaluator IPC payload exceeds limit');
    }
    const payload = JSON.parse(raw);
    if (payload.kind === 'rpc' && Buffer.byteLength(raw, 'utf8') > MAX_RPC_REQUEST_BYTES) {
      send({ kind: 'resource_limit', execution });
      throw new Error('Native request exceeds IPC limit');
    }
    if (
      (payload.kind === 'ready_to_complete' || payload.kind === 'done') &&
      typeof payload.error === 'string' &&
      Buffer.byteLength(payload.error, 'utf8') > MAX_TEXT_ITEM_BYTES
    ) {
      send({ kind: 'resource_limit', execution });
      throw new Error('Evaluator error output exceeds limit');
    }
    if (payload.kind === 'resource_limit') {
      send({ kind: 'resource_limit', execution });
      return undefined;
    }
    if (payload.kind === 'ready_to_complete') {
      completionReady.add(execution);
      // Node emits unhandledRejection after the microtask queue drains. A host
      // check-phase barrier lets those events arrive before we publish completion.
      setImmediate(() => {
        if (current !== execution) return;
        const unhandled = unhandledFailures.get(execution);
        const failure = payload.error ?? unhandled?.message;
        const trustedOrigin = payload.error
          ? normalizeFailureOrigin(payload.failureOrigin)
          : unhandled?.origin;
        if (!failureOrigins.has(execution) && failure) {
          failureOrigins.set(execution, trustedOrigin ?? { kind: 'js_rejection', stage: 'settle' });
        }
        unhandledFailures.delete(execution);
        executions.run(execution, () => controls.finish(execution, failure));
      });
    } else if (payload.kind === 'image') {
      if (!Array.isArray(payload.bytes) || payload.bytes.length > MAX_IMAGE_BYTES) {
        send({ kind: 'resource_limit', execution });
        throw new Error('Image output exceeds limit');
      }
      send({ kind: 'output', execution, content: imageOutput(Uint8Array.from(payload.bytes)) });
    } else if (payload.kind === 'done') {
      const origin = failureOrigins.get(execution);
      cancelExecutionTimers(execution);
      if (hasPendingRealmPromises(execution)) send({ kind: 'pending_async_work', execution });
      else
        send({
          ...payload,
          execution,
          ...(payload.error && origin ? { failureOrigin: origin } : {}),
        });
      failureOrigins.delete(execution);
      completionReady.delete(execution);
      current = undefined;
    } else send({ ...payload, execution });
    return undefined;
  } catch (error) {
    return error instanceof Error ? error.message : String(error);
  }
};
const initialize = vm.compileFunction(`return (__send)=>{${facadeFactory}}`, [], {
  parsingContext: context,
})();
const controls = initialize(bridge) as {
  begin(id: number): void;
  end(): void;
  complete(value: unknown, failure?: string): void;
  receive(raw: string): void;
  finish(id: number, failure?: string): void;
  originOf(error: unknown): unknown;
};
// Import-hook failures originate in Node. Return only a realm-owned Error to evaluated code.
const realmError = vm.compileFunction('return message=>new Error(message)', [], {
  parsingContext: context,
})() as (message: string) => Error;
const importModule = async (spec: string, parent?: string): Promise<vm.Module> => {
  try {
    const module = await loadModule(spec, parent);
    await evaluated(module);
    return module;
  } catch (error) {
    throw realmError(error instanceof Error ? error.message : String(error));
  }
};
const timers = new Map<number, { execution: number; timeout: NodeJS.Timeout }>();
let timerSequence = 0;
function cancelExecutionTimers(execution: number): void {
  for (const [id, timer] of timers) {
    if (timer.execution !== execution) continue;
    clearTimeout(timer.timeout);
    timers.delete(id);
  }
}
const initTimers = vm.compileFunction(
  `return (__schedule,__clear)=>{ const RealmError=Error;const toNumber=Number;globalThis.setTimeout=(callback,ms=0)=>{if(typeof callback!=='function')throw new RealmError('Timer callback must be a function');const delay=toNumber(ms);try{return __schedule(callback,delay);}catch(error){throw new RealmError(String(error?.message??error));}};globalThis.clearTimeout=id=>{if(typeof id==='number')__clear(id);}; };`,
  [],
  { parsingContext: context },
)();
initTimers(
  (callback: () => void, ms: number) => {
    const execution = executions.getStore();
    if (execution === undefined || execution !== current)
      throw new Error('Timer unavailable outside active execution');
    const id = ++timerSequence;
    timers.set(id, {
      execution,
      timeout: setTimeout(
        () => {
          timers.delete(id);
          if (execution !== current) return;
          try {
            callback();
          } catch {
            // A callback exception during a live cell must not be silently
            // reinterpreted as a deadline timeout. Fence synchronously before
            // publishing the failure: another same-turn timer must not have a
            // chance to dispatch native input while the parent handles IPC.
            current = undefined;
            cancelExecutionTimers(execution);
            controls.end();
            // Send no exception object, evaluated source or user content.
            send({ kind: 'timer_exception', execution });
          }
        },
        Math.min(Math.max(Number(ms) || 0, 0), 2147483647),
      ),
    });
    return id;
  },
  (id: number) => {
    const timer = timers.get(id);
    if (!timer || timer.execution !== executions.getStore() || timer.execution !== current) return;
    clearTimeout(timer.timeout);
    timers.delete(id);
  },
);
// Expose only a numeric monotonic clock. The object and callable belong to the
// evaluator realm; exposing Node's Performance object would leak host prototypes.
const initClock = vm.compileFunction(
  `return (__now)=>{Object.defineProperty(globalThis,'performance',{value:Object.freeze({now:()=>__now()}),writable:false,configurable:false});};`,
  [],
  { parsingContext: context },
)();
initClock(() => hostPerformance.now());

function contained(root: string, path: string): boolean {
  const rel = relative(root, path);
  return rel === '' || (!rel.startsWith('..') && !isAbsolute(rel));
}
async function loadModule(specifier: string, parent?: string): Promise<vm.Module> {
  if (isBuiltin(specifier) || specifier.startsWith('node:'))
    throw new Error('Builtin module imports are unavailable');
  let resolved: string | undefined;
  if (parent && (specifier.startsWith('./') || specifier.startsWith('../')))
    resolved = fileURLToPath(new URL(specifier, parent));
  else {
    if (specifier.startsWith('.') || isAbsolute(specifier) || specifier.startsWith('file:'))
      throw new Error('Import a package from an explicitly registered node_modules directory');
    for (const directory of moduleDirectories) {
      try {
        resolved = createRequire(join(dirname(directory), 'package.json')).resolve(specifier);
        break;
      } catch {
        /* try next registered root */
      }
    }
  }
  if (!resolved) throw new Error(`Module not found in registered directories: ${specifier}`);
  const canonical = await realpath(resolved);
  if (!moduleDirectories.some((directory) => contained(directory, canonical)))
    throw new Error('Module resolution escaped registered directories');
  const cached = modules.get(canonical);
  if (cached) return cached;
  const source = await readFile(canonical, 'utf8');
  if (canonical.endsWith('.json')) throw new Error('JSON imports are currently unsupported');
  const module = new vm.SourceTextModule(source, {
    context,
    identifier: pathToFileURL(canonical).href,
    initializeImportMeta(meta) {
      meta.url = pathToFileURL(canonical).href;
    },
    importModuleDynamically: (spec, owner) => importModule(spec, owner.identifier),
  });
  modules.set(canonical, module);
  try {
    await module.link((spec, owner) => loadModule(spec, owner.identifier));
  } catch (error) {
    modules.delete(canonical);
    throw error;
  }
  return module;
}
async function evaluated(module: vm.Module) {
  if (module.status === 'linked') await module.evaluate();
  if (module.status === 'errored') throw module.error;
}
process.on('message', (message) => {
  const msg = message as any;
  if (msg.kind === 'rpc_result') {
    try {
      const wire = JSON.stringify(msg);
      if (Buffer.byteLength(wire, 'utf8') > MAX_IPC_BYTES) {
        send({ kind: 'resource_limit', execution: current });
        return;
      }
      controls.receive(wire);
    } catch (error) {
      send({ kind: 'fatal', error: String(error) });
    }
    return;
  }
  if (msg.kind !== 'evaluate') return;
  if (
    typeof msg.code !== 'string' ||
    Buffer.byteLength(msg.code, 'utf8') > MAX_CODE_BYTES ||
    !Number.isSafeInteger(msg.timeoutMs) ||
    msg.timeoutMs < 1 ||
    msg.timeoutMs > MAX_EXECUTION_MS
  ) {
    send({ kind: 'resource_limit', execution: msg.execution });
    return;
  }
  moduleDirectories = msg.moduleDirectories;
  current = msg.execution;
  executions.run(msg.execution, () => {
    controls.begin(msg.execution);
    // Do not await/assimilate evaluator-owned promises in the Node realm.
    // The realm drains its own native tasks and publishes a JSON completion.
    let result: unknown;
    let failure: string | undefined;
    let stage: 'transform' | 'compile' | 'execute' = 'transform';
    try {
      const transformed = wrapAsync(msg.code);
      stage = 'compile';
      const script = new vm.Script(transformed, {
        filename: 'companion-cua',
        importModuleDynamically: (spec) => importModule(spec),
      });
      stage = 'execute';
      result = script.runInContext(context, { timeout: msg.timeoutMs });
    } catch (error) {
      // VM's synchronous deadline may beat the parent's wall timer. It must
      // retire the entire kernel, including bindings and deferred work.
      if (
        types.isNativeError(error) &&
        (error as NodeJS.ErrnoException).code === 'ERR_SCRIPT_EXECUTION_TIMEOUT'
      ) {
        current = undefined;
        send({ kind: 'execution_timeout', execution: msg.execution });
        return;
      }
      failure = error instanceof Error ? error.message : String(error);
      failureOrigins.set(
        msg.execution,
        stage === 'execute'
          ? { kind: 'js_exception', stage: 'execute' }
          : syntaxAccepted(msg.code)
            ? { kind: 'repl_transform', stage }
            : { kind: 'source_syntax', stage },
      );
    }
    controls.complete(result, failure);
  });
});
process.on('disconnect', () => process.exit(0));
send({ kind: 'ready' });
