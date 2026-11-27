import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { pages } from './shared-assets.mjs';

const dist = resolve(import.meta.dirname, '../dist');
const read = (file) => readFile(resolve(dist, file.replace(/^\//, '')), 'utf8');
const linkedAssets = new Set();
const fonts = new Set();
for (const page of pages) {
  const html = await read(page);
  assert.doesNotMatch(html, /\{\{app_name\}\}/, `Unexpanded name in ${page}`);
  assert.match(html, /<link rel="icon" href="(?:\/assets\/[^"]+|data:image\/svg\+xml[^"]+)"/);
  assert.match(html, /<link rel="stylesheet"[^>]* href="\/assets\/[^"]+\.css"/);
  if (page === 'index.html') {
    assert.match(html, /id="waitlist-form"[^>]*action="\/api\/waitlist"/);
    assert.match(html, /type="email"[^>]*required/);
    assert.match(html, /id="waitlist-status"[^>]*role="status"/);
    assert.match(html, /data-app-name="[^"]+"/);
    assert.match(html, /<script type="module"[^>]* src="\/assets\/[^"]+\.js"/);
    const tutorials = [...html.matchAll(/<video src="(\/assets\/[^"]+\.mp4)" poster="(\/assets\/[^"]+\.jpg)"[^>]* muted[^>]* playsinline/g)];
    assert(tutorials.length > 0, 'No muted, inline tutorial videos on the landing page');
    await Promise.all(tutorials.flatMap(([, video, poster]) => [video, poster]).map((file) => readFile(resolve(dist, file.slice(1)))));
  }
  for (const [, asset] of html.matchAll(/(?:href|src)="(\/assets\/[^"]+)"/g)) linkedAssets.add(asset);
}
for (const asset of linkedAssets) {
  const contents = await read(asset);
  assert.doesNotMatch(contents, /sb_secret_|SUPABASE_SECRET_KEY|WAITLIST_IP_SALT/, `Server configuration leaked into ${asset}`);
  if (!asset.endsWith('.css')) continue;
  for (const [, font] of contents.matchAll(/url\((\/assets\/[^)]+\.ttf)\)/g)) fonts.add(font);
}
assert(fonts.size > 0, 'No local fonts in the bundled CSS');
await Promise.all([...fonts].map((font) => readFile(resolve(dist, font.slice(1)))));
assert.match(await read('geist-license.txt'), /SIL OPEN FONT LICENSE/);
console.log(`Verified ${pages.length} built pages, bundled assets and the font licence.`);
