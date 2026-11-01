import vm from 'node:vm';
import { types } from 'node:util';
import { AsyncLocalStorage } from 'node:async_hooks';
import { performance as hostPerformance } from 'node:perf_hooks';
import { readFile, realpath } from 'node:fs/promises';
import { createRequire, isBuiltin } from 'node:module';
import { dirname, isAbsolute, join, relative } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { wrapAsync } from './repl.js';
import { facadeFactory } from './facade.js';
import { imageOutput } from './image-output.js';

// An independent worker is the kill boundary. VM is capability reduction, not an OS sandbox.
const context = vm.createContext({}, { codeGeneration: { strings: false, wasm: false } });
const executions = new AsyncLocalStorage<number>();
let current: number | undefined;
const unhandledFailures = new Map<number, string>();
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
  if (execution !== undefined && execution === current && !unhandledFailures.has(execution))
    unhandledFailures.set(execution, errorMessage(error));
});
let moduleDirectories: string[] = [];
const modules = new Map<string, vm.Module>();
const send = (message: unknown) => process.send?.(message);
const bridge = (raw: unknown): string | undefined => {
  try {
    const execution = executions.getStore();
    if (execution === undefined || execution !== current)
      throw new Error('Execution expired; no native dispatch or output allowed');
    if (typeof raw !== 'string') throw new Error('Bridge requires JSON');
    const payload = JSON.parse(raw);
    if (payload.kind === 'ready_to_complete') {
      // Node emits unhandledRejection after the microtask queue drains. A host
      // check-phase barrier lets those events arrive before we publish completion.
      setImmediate(() => {
        if (current !== execution) return;
        const failure = payload.error ?? unhandledFailures.get(execution);
        unhandledFailures.delete(execution);
        executions.run(execution, () => controls.finish(execution, failure));
      });
    } else if (payload.kind === 'image')
      send({ kind: 'output', execution, content: imageOutput(Uint8Array.from(payload.bytes)) });
    else send({ ...payload, execution });
    if (payload.kind === 'done') current = undefined;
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
  complete(value: unknown, failure?: string): void;
  receive(raw: string): void;
  finish(id: number, failure?: string): void;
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
const timers = new Map<number, NodeJS.Timeout>();
let timerSequence = 0;
const initTimers = vm.compileFunction(
  `return (__schedule,__clear)=>{ const RealmError=Error;const toNumber=Number;globalThis.setTimeout=(callback,ms=0)=>{if(typeof callback!=='function')throw new RealmError('Timer callback must be a function');const delay=toNumber(ms);try{return __schedule(callback,delay);}catch(error){throw new RealmError(String(error?.message??error));}};globalThis.clearTimeout=id=>{if(typeof id==='number')__clear(id);}; };`,
  [],
  { parsingContext: context },
)();
initTimers(
  (callback: () => void, ms: number) => {
    const id = ++timerSequence;
    timers.set(
      id,
      setTimeout(
        () => {
          timers.delete(id);
          try {
            callback();
          } catch {
            /* late callbacks cannot publish */
          }
        },
        Math.min(Math.max(Number(ms) || 0, 0), 2147483647),
      ),
    );
    return id;
  },
  (id: number) => {
    clearTimeout(timers.get(id));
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
      controls.receive(JSON.stringify(msg));
    } catch (error) {
      send({ kind: 'fatal', error: String(error) });
    }
    return;
  }
  if (msg.kind !== 'evaluate') return;
  moduleDirectories = msg.moduleDirectories;
  current = msg.execution;
  executions.run(msg.execution, () => {
    controls.begin(msg.execution);
    // Do not await/assimilate evaluator-owned promises in the Node realm.
    // The realm drains its own native tasks and publishes a JSON completion.
    let result: unknown;
    let failure: string | undefined;
    try {
      const script = new vm.Script(wrapAsync(msg.code), {
        filename: 'companion-cua',
        importModuleDynamically: (spec) => importModule(spec),
      });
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
    }
    controls.complete(result, failure);
  });
});
process.on('disconnect', () => process.exit(0));
send({ kind: 'ready' });
