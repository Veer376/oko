import test from 'node:test';
import assert from 'node:assert/strict';
import { fork } from 'node:child_process';
import { once } from 'node:events';

test('real VM synchronous timeout emits retirement instead of ordinary completion', async (t) => {
  const worker = fork(new URL('../dist/runtime/worker.js', import.meta.url), [], {
    execArgv: ['--experimental-vm-modules', '--disable-warning=ExperimentalWarning'],
    stdio: ['ignore', 'ignore', 'pipe', 'ipc'],
  });
  t.after(() => worker.kill('SIGKILL'));
  const [ready] = await once(worker, 'message', { signal: AbortSignal.timeout(10000) });
  assert.equal(ready.kind, 'ready');
  const receipt = once(worker, 'message', { signal: AbortSignal.timeout(10000) });
  worker.send({
    kind: 'evaluate',
    execution: 1,
    code: 'while(true){}',
    timeoutMs: 30,
    moduleDirectories: [],
  });
  const [message] = await receipt;
  assert.deepEqual(message, { kind: 'execution_timeout', execution: 1 });
});
