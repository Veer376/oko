import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { apiCatalog, apiGroups } from '../src/api-catalog.ts';

const facade = readFileSync(new URL('../../../ComputerUse/src/runtime/facade.ts', import.meta.url), 'utf8');
const reference = readFileSync(new URL('../../../ComputerUse/src/native/documentation.ts', import.meta.url), 'utf8');
const mcp = readFileSync(new URL('../../../ComputerUse/src/mcp-tools.ts', import.meta.url), 'utf8');
const methods = (source: string) => [...source.matchAll(/\basync\s+([A-Za-z]\w*)\s*\(/g)].map(match => match[1]);
const ids = (prefix: string) => apiCatalog.filter(api => api.id.startsWith(prefix)).map(api => api.id.slice(prefix.length)).sort();

test('catalog is unique, bounded, searchable metadata without embedded secrets', () => {
  assert.equal(new Set(apiCatalog.map(api => api.id)).size, apiCatalog.length);
  for (const api of apiCatalog) {
    assert.ok(apiGroups.includes(api.group));
    for (const key of ['name', 'signature', 'summary', 'args', 'returns', 'example', 'caveat', 'source'] as const)
      assert.ok(api[key].trim(), `${api.id}: ${key} must be documented`);
    assert.ok(api.source.startsWith('ComputerUse/'));
  }
});

test('catalog and bundled reference match the public facade, including the absence of raw native methods', () => {
  const bound = facade.slice(facade.indexOf('const bound='), facade.indexOf('const cua='));
  const top = facade.slice(facade.indexOf('const cua='), facade.indexOf('globalThis.cua='));
  assert.deepEqual(ids('app.'), methods(bound).sort());
  assert.deepEqual(ids('cua.'), methods(top).sort());
  assert.deepEqual(ids('cua.computer.'), []);
  for (const api of apiCatalog.filter(api => /^(app|cua)\./.test(api.id)))
    assert.ok(reference.includes(api.id + '('), api.id + ' missing from shipped reference');
  assert.deepEqual(ids('nodeRepl.'), ['emitImage', 'write']);
  assert.deepEqual(ids('mcp.'), [...mcp.matchAll(/name: '([a-z_]+)'/g)].map(match => match[1]).sort());
});
