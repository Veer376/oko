#!/usr/bin/env node
// Independent read-only TASK-011 artifact test. This tests local HTML logic,
// not whether a CUA input was delivered in the original Chrome session.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const paths = process.argv.slice(2);
if (!paths.length) throw new Error('Supply at least one TASK-011 HTML artifact path');
for (const path of paths) {
  const html = readFileSync(path, 'utf8');
  for (const name of ['Client', 'DNS', 'Cloudflare Edge', 'Origin', 'Cache hit', 'Cache miss', 'WAF block']) {
    assert(html.includes(name), path + ': missing ' + name);
  }
  const script = html.match(/<script[^>]*>([\s\S]*?)<\/script>/i)?.[1];
  assert(script, path + ': interactive script missing');
  const nodes = new Map();
  const node = (id) => {
    if (!nodes.has(id)) nodes.set(id, {
      id, textContent: '', attributes: {}, classList: { toggle() {} },
      setAttribute(key, value) { this.attributes[key] = value; },
      onclick: null,
    });
    return nodes.get(id);
  };
  for (const id of ['miss', 'hit', 'block', 'client', 'dns', 'edge', 'origin', 'result', 'route', 'detail']) node(id);
  const ctx = { document: {
    getElementById: node,
    querySelectorAll: () => ['miss', 'hit', 'block'].map(node),
  }};
  runInNewContext(script, ctx, { timeout: 1000, filename: path });
  const currentRoute = () => node('route').textContent || node('result').textContent;
  const activate = (mode) => {
    if (typeof node(mode).onclick === 'function') node(mode).onclick();
    else runInNewContext('setRoute(' + JSON.stringify(mode) + ')', ctx, { timeout: 1000 });
  };
  activate('hit');
  assert.match(currentRoute(), /Client.*DNS.*Edge.*Client.*cache hit/i);
  assert.match(node('detail').textContent, /without requesting the origin|No origin fetch occurs/i);
  activate('block');
  assert.match(currentRoute(), /BLOCKED.*WAF/i);
  assert.match(node('detail').textContent, /origin receives no|origin is not contacted/i);
  activate('miss');
  assert.match(currentRoute(), /Client.*DNS.*Edge.*Origin.*cache miss/i);
  assert.match(node('detail').textContent, /origin/i);
  console.log('PASS: ' + path + ' — four stages and three deterministic route states');
}
