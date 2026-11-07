import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { apiCatalog, apiGroups } from '../src/api-catalog.ts';

const facade = readFileSync(new URL('../../../ComputerUse/src/runtime/facade.ts', import.meta.url), 'utf8');
const contract = readFileSync(new URL('../../../ComputerUse/src/native/contract.ts', import.meta.url), 'utf8');
const provider = readFileSync(new URL('../../../ComputerUse/src/native/provider.ts', import.meta.url), 'utf8');
const server = readFileSync(new URL('../../../ComputerUse/src/server.ts', import.meta.url), 'utf8');
const methods = (source: string) => [...source.matchAll(/\basync\s+([A-Za-z]\w*)\s*\(/g)].map(match => match[1]);
const ids = (prefix: string) => apiCatalog.filter(api => api.id.startsWith(prefix)).map(api => api.id.slice(prefix.length)).sort();

test('catalog is unique, bounded, searchable metadata without embedded secrets', () => {
  assert.equal(new Set(apiCatalog.map(api => api.id)).size, apiCatalog.length);
  assert.ok(apiCatalog.length > 30);
  for (const api of apiCatalog) {
    assert.ok(apiGroups.includes(api.group));
    for (const key of ['name', 'signature', 'summary', 'args', 'returns', 'example', 'caveat', 'source'] as const)
      assert.ok(api[key].trim(), `${api.id}: ${key} must be documented`);
    assert.ok(api.source.startsWith('ComputerUse/'));
  }
});

test('all native and browser low-level methods are documented, with none invented', () => {
  const list = contract.match(/export const methodNames\s*=\s*\[([\s\S]*?)\]\s*as const/);
  assert.ok(list, 'native method source declaration missing');
  const nativeMethods = [...list[1].matchAll(/'([a-z_]+)'/g)].map(match => match[1]).sort();
  assert.deepEqual(ids('cua.computer.'), nativeMethods);
  assert.deepEqual(ids('cua.computer.').filter(name => name.startsWith('browser_')),
    ['browser_click', 'browser_navigate', 'browser_snapshot', 'browser_tabs', 'browser_type']);
  assert.match(facade, /for\(const method of \$\{JSON\.stringify\(/, 'runtime binds native contract methods');
});

test('all bound application methods are in API Explorer', () => {
  const start = facade.indexOf('const bound=initialApp=>');
  const end = facade.indexOf('const computer=', start);
  assert.ok(start >= 0 && end > start);
  const block = facade.slice(start, end);
  assert.deepEqual(ids('app.'), methods(block).sort());
});

test('all top-level CUA functions and output helpers are documented', () => {
  const start = facade.indexOf('const cua={computer:Object.freeze(computer),');
  const end = facade.indexOf('cua.initialize=cua.getState;', start);
  assert.ok(start >= 0 && end > start);
  assert.deepEqual(ids('cua.').filter(name => name !== 'getBrowser' && !name.startsWith('computer.') && !name.startsWith('browser.')),
    [...methods(facade.slice(start, end)), 'initialize'].sort());
  assert.deepEqual(ids('cua.browser.'), ['click', 'navigate', 'snapshot', 'tabs', 'type']);
  assert.match(facade, /globalThis\.nodeRepl=Object\.freeze\(\{write,emitImage:/);
  assert.deepEqual(ids('nodeRepl.'), ['emitImage', 'write']);
});

test('native-only refusals and missing browser API are explicitly visible', () => {
  assert.match(provider, /const unsupported = \['paste'\]/);
  assert.match(provider, /unsupported_capability: drag capture binding is not mapped/);
  assert.equal(apiCatalog.find(api => api.id === 'app.paste')?.status, 'refused');
  assert.equal(apiCatalog.find(api => api.id === 'app.drag')?.status, 'refused');
  assert.equal(apiCatalog.find(api => api.id === 'cua.getBrowser')?.status, 'absent');
  assert.doesNotMatch(facade, /async getBrowser\(/);
  assert.match(server, /nativeCapabilities/);
});
